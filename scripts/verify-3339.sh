#!/usr/bin/env bash
# verify-3339.sh — evidence runner for #3339
#   （handlers per-test reset hot path：profiling + 一次性批处理优化 + 包级隔离评估）
#
# Usage:
#   bash scripts/verify-3339.sh r1              # 基线 profiling（全包 -json + 五阶段采样）
#   bash scripts/verify-3339.sh r2              # fix commit 对照（同命令 + 守卫用例）
#   bash scripts/verify-3339.sh r3              # 包级隔离评估（只读计算）
#   bash scripts/verify-3339.sh r4              # 文档口径锚点
#   bash scripts/verify-3339.sh r1 r2 r3 r4     # 顺序渲染
#   bash scripts/verify-3339.sh selftest        # R1 负例对照（空输入必须判红；
#                                               #   结果作为附录写进 R1 产物本身，
#                                               #   不新开证据文件）
#
# Each row writes docs/evidence/3339/<ROW>.txt (provenance first line, RESULT last)
# and reconciles the whole plan contract through scripts/verify-lib.sh.
#
# Heavy runs go through gate-run.sh (host lock, --no-cache); raw logs are cached
# under tmp/3339/ so a re-render never re-runs the ~15 min suite.
#
# Environment:
#   TUNELOOP_TEST_DB        test database (default: tuneloop_test_3339)
#   VERIFY_3339_WORK        raw log cache dir (default: <repo>/tmp/3339)
#   VERIFY_3339_NO_LOCK=1   run heavy commands without the host lock (debug only)
#   FIX_REF                 overrides the commit a row is attributed to
#
# Rows: r1 r2 r3 r4 render evidence; `selftest` re-renders R1 from empty inputs
# as a negative control (proves the self-check turns red instead of green) and
# appends that output to the R1 artifact. The proof lives inside the declared
# artifact on purpose: a separate file would be an undeclared path and pre-ready
# P6 fails on changed files that the Accepted Plan does not list.
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="e557c364670b7f63623b6cdcde0b95e6d5a8fa9f"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIXTURE_ADD_PIN="fe6ab86b6ae53968400a1fe2b3526505c3f8951d"
git rev-parse --verify "${FIXTURE_ADD_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIXTURE_ADD_PIN not resolvable: $FIXTURE_ADD_PIN" >&2; exit 2; }

# --- Rev 4 (audit Round 1, Bug 1): never inherit the skip-on-missing-DB escape
# hatch. testfixtures/db.go turns "no test database" into t.Skipf when
# TUNELOOP_TEST_ALLOW_SKIP=1; a runner that inherits it would count 1422 skipped
# tests and emit zeroed samples while still printing RESULT: PASS. Unset it
# before anything (including provenance) can read the environment, and pass
# `env -u` on the go test lines as a second layer.
unset TUNELOOP_TEST_ALLOW_SKIP

ISSUE=3339
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_ROOT/docs/evidence/$ISSUE"
WORK_DIR="${VERIFY_3339_WORK:-$REPO_ROOT/tmp/3339}"
TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3339}"
GATE_RUN="$HOME/.config/opencode/scripts/gate-run.sh"
HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
PLAN="$REPO_ROOT/docs/evidence/$ISSUE/plan.md"
perf3339_rounds_note=20

# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

mkdir -p "$OUT_DIR" "$WORK_DIR" || exit 2
cd "$REPO_ROOT" || exit 2
# Runner that produced the cached raw logs (persisted across re-renders).
RUNNER="$(cat "$WORK_DIR/runner" 2>/dev/null || true)"
RUNNER="${RUNNER:-unknown}"

# --- Rev 3 (D11/D12): one provenance anchor for the whole bundle ------------
# pre-ready P14 compares a single build/commit per bundle and has no ancestor
# tolerance, so every row prints this one line. The measurement tree is a body
# statement on R1 (MEASURED_AT_COMMIT + the three integer tokens), never a
# second anchor. Compute it before any artifact is written: verify_lib_dirty()
# counts tracked files, so per-row recomputation would turn rows 2..4 dirty.
FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
ANCHOR="${FIX_REF:-$FIX_COMMIT_PIN}"
PROV_LINE="$(FIX_REF="$ANCHOR" verify_lib_provenance "$ISSUE")" || exit 2
case "$PROV_LINE" in
  *'dirty=false'*) : ;;
  *)
    echo "ERROR:PROVENANCE_DIRTY $PROV_LINE" >&2
    echo "REFRESH: git checkout -- docs/evidence/$ISSUE" >&2
    exit 2
    ;;
esac

usage() {
  # header block = lines 2..(first `set -uo pipefail`), so adding flags never
  # silently truncates the help text again.
  awk 'NR > 1 { if ($0 == "set -uo pipefail") exit; sub(/^# ?/, ""); print }' "$0"
  exit 2
}

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-4]) ROWS+=("$1"); shift ;;
    selftest) ROWS+=("selftest"); shift ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
[ "${#ROWS[@]}" -gt 0 ] || usage

# ---------------------------------------------------------------------------
# heavy command wrapper (per-command host lock; D3)
# ---------------------------------------------------------------------------
run_heavy() { # <command> ; prints nothing, returns command exit code
  local cmd="$1" rc
  _persist_runner() { printf '%s\n' "$RUNNER" > "$WORK_DIR/runner"; }
  if [ "${VERIFY_3339_NO_LOCK:-0}" = "1" ]; then
    RUNNER=unlocked
    _persist_runner
    ( cd "$REPO_ROOT" && bash -c "$cmd" )
    return $?
  fi
  if [ -x "$GATE_RUN" ]; then
    RUNNER=gate-run
    _persist_runner
    bash "$GATE_RUN" --repo "$REPO_ROOT" --commit "$(git -C "$REPO_ROOT" rev-parse HEAD)" \
      --command "$cmd" --log "$WORK_DIR/gate-run.log" --no-cache >/dev/null 2>&1
    rc=$?
    return "$rc"
  fi
  if [ -x "$HEAVY_RUN" ]; then
    RUNNER=heavy-run
    _persist_runner
    ( cd "$REPO_ROOT" && bash "$HEAVY_RUN" --scope host -- bash -c "$cmd" )
    return $?
  fi
  RUNNER=direct
  _persist_runner
  ( cd "$REPO_ROOT" && bash -c "$cmd" )
}

# ---------------------------------------------------------------------------
# json / log helpers
# ---------------------------------------------------------------------------
jsonl_ok() { # <file> -> 0 when it holds at least one package/test event
  [ -s "$1" ] && jq -e 'select(.Action=="run")' "$1" >/dev/null 2>&1
}

handlers_elapsed_sec() { # <jsonl>; a failing package still reports Elapsed on its fail event
  { jq -r 'select(.Action=="pass" and .Test==null and .Package=="tuneloop-backend/handlers") | .Elapsed' "$1"
    jq -r 'select(.Action=="fail" and .Test==null and .Package=="tuneloop-backend/handlers") | .Elapsed' "$1"
  } | tail -1 | awk '{printf "%d", $1+0.5}'
}

handlers_test_cases() { # <jsonl> -> top-level test count
  jq -r 'select(.Action=="run" and .Package=="tuneloop-backend/handlers" and .Test!=null) | .Test' "$1" \
    | grep -v '/' | sort -u | wc -l | tr -d ' '
}

suite_failures() { # <jsonl> -> "pkg<TAB>test" unique, failures only
  jq -r 'select(.Action=="fail" and .Test!=null) | "\(.Package)\t\(.Test)"' "$1" | sort -u
}

package_table() { # <jsonl> -> "pkg<TAB>sec" sorted desc (failed packages included)
  jq -r 'select((.Action=="pass" or .Action=="fail") and .Test==null) | "\(.Package)\t\(.Elapsed)"' "$1" \
    | awk -F'\t' '{printf "%s\t%d\n", $1, $2+0.5}' | sort -t$'\t' -k2 -rn
}

perf_stat() { # <log> <PHASE_UPPER> <P50|P90>
  local log="$1" phase="$2" kind="$3"
  grep -oE "PERF339_${phase}_${kind}_MS=[0-9]+" "$log" 2>/dev/null | tail -1 | cut -d= -f2
}

artifact_token() { # <artifact> <NAME>
  grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | head -1 | cut -d= -f2
}

ratio_pct() { # <after> <before> -> rounded percent
  awk -v a="$1" -v b="$2" 'BEGIN { if (b+0 <= 0) { print 0; exit } printf "%d", (a*100/b)+0.5 }'
}

ceil_div() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%d", int((a+b-1)/b) }'; }

base_commit() { # <file> -> sha (records HEAD when the base run starts)
  if [ ! -s "$1" ]; then git -C "$REPO_ROOT" rev-parse HEAD > "$1"; fi
  cat "$1"
}

# --- Rev 2 R2 helpers: probe-phase sampling + differential failure sets -------

perf_stage_present() { # <log> <PHASE> -> 0 when both percentiles are > 0
  local log="$1" phase="$2" p q
  p="$(perf_stat "$log" "$phase" P50)"; q="$(perf_stat "$log" "$phase" P90)"
  [ -n "${p:-}" ] && [ -n "${q:-}" ] && [ "$p" -gt 0 ] && [ "$q" -gt 0 ]
}

perf_samples_ok() { # <log> -> 0 when the fixture ran the full 20-round set and passed
  # The fixture Fatals when a phase produced no samples and always samples
  # perf3339Rounds times, so a PASS line + the constant + every phase row is a
  # faithful "20 rounds present" statement (the log only carries aggregates).
  local log="$1"
  [ -s "$log" ] || return 1
  grep -q '^--- PASS: TestPerf3339FixturePhases' "$log" || return 1
  local rounds
  rounds="$(grep -oE 'perf3339Rounds[[:space:]]*=[[:space:]]*[0-9]+' \
    "$REPO_ROOT/backend/handlers/testperf_3339_test.go" 2>/dev/null | grep -oE '[0-9]+$' | head -1)"
  [ "${rounds:-0}" = "$perf3339_rounds_note" ] || return 1
  local phase
  for phase in SCHEMA_PROBE EMPTY_PROBE TRUNCATE SEED TOTAL; do
    perf_stage_present "$log" "$phase" || return 1
  done
  return 0
}

probe_sum_from_perf() { # <log> -> schema_probe + empty_probe p50
  local s e
  s="$(perf_stat "$1" SCHEMA_PROBE P50)"; e="$(perf_stat "$1" EMPTY_PROBE P50)"
  awk -v a="${s:-0}" -v b="${e:-0}" 'BEGIN { printf "%d", a+b }'
}

probe_sum_from_artifact() { # <R1 artifact> -> schema_probe + empty_probe p50 (fallback)
  local art="$1" s e
  s="$(awk -F'|' '/^\| *SCHEMA_PROBE *\|/{v=$3; gsub(/ /,"",v); if (v ~ /^[0-9]+$/) print v; exit}' "$art" 2>/dev/null)"
  e="$(awk -F'|' '/^\| *EMPTY_PROBE *\|/{v=$3; gsub(/ /,"",v); if (v ~ /^[0-9]+$/) print v; exit}' "$art" 2>/dev/null)"
  awk -v a="${s:-0}" -v b="${e:-0}" 'BEGIN { printf "%d", a+b }'
}

first_error_line() { # <jsonl> <test> -> one-line first failure reason
  local json="$1" test="$2" line
  line="$(jq -r --arg t "$test" 'select(.Test==$t and .Output!=null) | .Output' "$json" 2>/dev/null \
    | tr -d '\033' | sed 's/\[[0-9;]*m//g' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' \
    | grep -vE '^(=== (RUN|PAUSE|CONT|NAME)|$)' \
    | grep -E '\.go:[0-9]+:|Error:|context deadline exceeded|dial tcp|FAIL' \
    | head -1)"
  if [ -z "$line" ]; then
    line="(no single-line reason in go test -json output)"
  fi
  printf '%s' "$line" | tr '|' '/' | cut -c1-160
}

# ---------------------------------------------------------------------------
# R1 — baseline profiling (measurement fixture only, no optimisation yet)
# ---------------------------------------------------------------------------
base_command() {
  local json="$1" perf="$2" summary="$3"
  cat <<EOF
cd backend
TUNELOOP_TEST_DB=$TEST_DB env -u TUNELOOP_TEST_ALLOW_SKIP go test ./... -count=1 -json -timeout 30m -p 1 > '$json' 2> '$json.err'
SUITE_RC=\$?
TUNELOOP_PERF_3339=1 TUNELOOP_TEST_DB=$TEST_DB env -u TUNELOOP_TEST_ALLOW_SKIP go test ./handlers -run '^TestPerf3339FixturePhases\$' -count=1 -v > '$perf' 2>&1
PERF_RC=\$?
printf 'SUITE_EXIT=%s\nPERF_EXIT=%s\n' "\$SUITE_RC" "\$PERF_RC" > '$summary'
[ "\$SUITE_RC" = "0" ] && [ "\$PERF_RC" = "0" ]
EOF
}

ensure_base_run() {
  local json="$WORK_DIR/handlers-base.jsonl"
  local perf="$WORK_DIR/perf-base.log"
  local summary="$WORK_DIR/base-summary.txt"
  local commit_file="$WORK_DIR/base.commit"
  base_commit "$commit_file" >/dev/null
  # A red baseline is still valid evidence (the suite may carry pre-existing
  # environment failures); only missing raw logs trigger a re-run.
  if jsonl_ok "$json" && grep -q 'PERF339_TOTAL_P50_MS=' "$perf" 2>/dev/null; then
    [ -s "$summary" ] || printf 'SUITE_EXIT=unknown\nPERF_EXIT=unknown\n' > "$summary"
    return 0
  fi
  echo "INFO: running baseline suite (heavy, ~20 min)" >&2
  run_heavy "$(base_command "$json" "$perf" "$summary")"
}

emit_r1() { # <out-file>
  # Rev 4 (audit Round 1, Bug 2): inputs default to WORK_DIR; the `selftest` row
  # points them at an empty directory so the self-check below is exercised for
  # real instead of being asserted by hand.
  local in_dir="${VERIFY_3339_INPUT_DIR:-$WORK_DIR}"
  local json="$in_dir/handlers-base.jsonl"
  local perf="$in_dir/perf-base.log"
  local sha runtime cases calls p50 p90 share
  local measured fixture_commit match=0 predates=0 ancestor=0
  local top10_rows=0 phase_rows=0
  local -a failures=()
  sha="$(base_commit "$in_dir/base.commit")"

  # --- baseline decidability (Rev 3 / D11) ----------------------------------
  # The first line is anchored to the generation commit, so "which tree was
  # measured" has to be provable from the body: the recorded sha must be the
  # measurement-fixture commit, must predate the optimisation (its db.go has no
  # information_schema probe), and must live in this history.
  measured="$(git rev-parse "${sha}^{commit}" 2>/dev/null || printf '%s' "$sha")"
  # Rev 5: the fixture's identity is the commit that *introduced* it, not the
  # newest commit touching the file. A later repair keeps the measurement
  # fixture in place while adding a cleanup (Rev 5 restores the run DB after the
  # DDL-fallback guard), so "last commit touching the file" would drift to the
  # repair commit and break the cross-check against the cached base tree without
  # saying anything new about the cache.
  fixture_commit="${fixture_commit:-$FIXTURE_ADD_PIN}"
  [ -n "$fixture_commit" ] && [ "$fixture_commit" = "$measured" ] && match=1
  if git cat-file -e "${measured}:backend/handlers/testfixtures/db.go" 2>/dev/null; then
    local schema_hits
    schema_hits="$(git show "${measured}:backend/handlers/testfixtures/db.go" 2>/dev/null | grep -c information_schema || true)"
    [ "${schema_hits:-0}" = "0" ] && predates=1
  fi
  git merge-base --is-ancestor "$measured" HEAD 2>/dev/null && ancestor=1

  jsonl_ok "$json" || echo "ERROR: base json log missing/invalid: $json" >&2
  runtime="$(handlers_elapsed_sec "$json")"; runtime="${runtime:-0}"
  cases="$(handlers_test_cases "$json")"; cases="${cases:-0}"
  calls="$(grep -o 'SetupTestDB(' "$REPO_ROOT"/backend/handlers/*_test.go 2>/dev/null | wc -l | tr -d ' ')"
  p50="$(perf_stat "$perf" TOTAL P50)"; p50="${p50:-0}"
  p90="$(perf_stat "$perf" TOTAL P90)"; p90="${p90:-0}"
  share="$(awk -v p="$p50" -v c="$calls" -v r="$runtime" 'BEGIN { if (r*1000 <= 0) { print 0; exit } printf "%d", (p*c*100/(r*1000))+0.5 }')"

  # --- Rev 4 (audit Round 1, Bug 2): count first, emit second ----------------
  # Both row counts used to be hardcoded (`TOP10_ROW_COUNT=10`,
  # `PHASE_ROW_COUNT=5`), so a short or empty input still produced a token line
  # that satisfied the contract. They are now measured from the same streams
  # that build the tables, and the self-check below turns the row red when any
  # load-bearing input is zero.
  local top10_body phase_body
  top10_body="$(jq -r 'select(.Action=="pass" and .Test!=null and .Package=="tuneloop-backend/handlers") | "\(.Elapsed)\t\(.Test)"' "$json" 2>/dev/null \
    | grep -v $'\t.*/' | sort -rn | head -10 \
    | awk -F'\t' '{ printf "| %d | %s | %s |\n", NR, $2, $1 }')"
  top10_rows="$(printf '%s\n' "$top10_body" | grep -c '^| [0-9]' || true)"
  top10_rows="${top10_rows:-0}"

  local phase pcol qcol
  phase_body=""
  for phase in SCHEMA_PROBE EMPTY_PROBE TRUNCATE SEED TOTAL; do
    pcol="$(perf_stat "$perf" "$phase" P50)"; qcol="$(perf_stat "$perf" "$phase" P90)"
    pcol="${pcol:-0}"; qcol="${qcol:-0}"
    phase_body+="$(printf '| %s | %s | %s |\n' "$phase" "$pcol" "$qcol")"$'\n'
    if [ "$pcol" -gt 0 ] && [ "$qcol" -gt 0 ]; then
      phase_rows=$((phase_rows + 1))
    else
      failures+=("phase_${phase,,}_missing")
    fi
  done

  [ "$cases" -gt 0 ] || failures+=("test_cases_zero")
  [ "$runtime" -gt 0 ] || failures+=("runtime_zero")
  [ "$p50" -gt 0 ] || failures+=("reset_p50_zero")
  [ "$p90" -gt 0 ] || failures+=("reset_p90_zero")
  [ "$calls" -gt 0 ] || failures+=("reset_calls_zero")
  [ "$top10_rows" -eq 10 ] || failures+=("top10_rows=${top10_rows}")
  [ "$phase_rows" -eq 5 ] || failures+=("phase_rows=${phase_rows}")

  echo "$PROV_LINE"
  echo "# row=R1 profiling (base: measurement fixture, no optimisation)"
  echo "RUNNER=$RUNNER"
  echo "TEST_DB=$TEST_DB"
  echo "perf_rounds=$perf3339_rounds_note"
  echo "MEASURED_AT_COMMIT=$measured"
  echo "BASE_MEASURED_AT_MATCH=$match"
  echo "BASE_PREDATES_OPTIMISATION=$predates"
  echo "MEASURED_AT_COMMIT_IS_ANCESTOR=$ancestor"
  echo "HANDLERS_RUNTIME_SEC=$runtime"
  echo "HANDLERS_TEST_CASES=$cases"
  echo "TOP10_ROW_COUNT=$top10_rows"
  echo "PHASE_ROW_COUNT=$phase_rows"
  echo "RESET_P50_MS_BEFORE=$p50"
  echo "RESET_P90_MS_BEFORE=$p90"
  echo "RESET_CALLS=$calls"
  echo "RESET_SHARE_PCT_BEFORE=$share"
  echo
  echo "## Self checks"
  echo
  echo "| check | expected | observed | verdict |"
  echo "|-------|----------|----------|---------|"
  printf '| test cases | > 0 | %s | %s |\n' "$cases" "$([ "$cases" -gt 0 ] && echo PASS || echo FAIL)"
  printf '| handlers wall clock (s) | > 0 | %s | %s |\n' "$runtime" "$([ "$runtime" -gt 0 ] && echo PASS || echo FAIL)"
  printf '| reset p50/p90 (ms) | > 0 | %s / %s | %s |\n' "$p50" "$p90" "$([ "$p50" -gt 0 ] && [ "$p90" -gt 0 ] && echo PASS || echo FAIL)"
  printf '| setup call sites | > 0 | %s | %s |\n' "$calls" "$([ "$calls" -gt 0 ] && echo PASS || echo FAIL)"
  printf '| top-10 rows | 10 | %s | %s |\n' "$top10_rows" "$([ "$top10_rows" -eq 10 ] && echo PASS || echo FAIL)"
  printf '| phase rows | 5 | %s | %s |\n' "$phase_rows" "$([ "$phase_rows" -eq 5 ] && echo PASS || echo FAIL)"
  if [ "${#failures[@]}" -gt 0 ]; then
    echo
    echo "SELFCHECK: FAIL $(IFS=,; printf '%s' "${failures[*]}")"
    echo "SELFCHECK_NOTE: zeroed/missing inputs are treated as a red row, not a green one"
  else
    echo "SELFCHECK: PASS"
  fi
  echo
  echo "## Top 10 slowest tests (tuneloop-backend/handlers, go test -json)"
  echo
  echo "| rank | test | elapsed_s |"
  echo "|------|------|-----------|"
  if [ "$top10_rows" -gt 0 ]; then
    printf '%s\n' "$top10_body"
  else
    echo "| - | (no passing test events in the input) | - |"
  fi
  echo
  echo "## Per-test reset phases (p50/p90 over ${perf3339_rounds_note} rounds)"
  echo
  echo "| phase | p50_ms | p90_ms |"
  echo "|-------|--------|--------|"
  printf '%s' "$phase_body"
  echo
  echo "## Package elapsed (cd backend && go test ./... -json -p 1)"
  echo
  echo "| package | elapsed_s |"
  echo "|---------|-----------|"
  package_table "$json" | while IFS=$'\t' read -r pkg sec; do
    [ -n "${pkg:-}" ] || continue
    printf '| %s | %s |\n' "$pkg" "$sec"
  done
  [ "${#failures[@]}" -eq 0 ]
}

# ---------------------------------------------------------------------------
# R2 — fix commit: same commands, plus the two semantic guards
# ---------------------------------------------------------------------------
fix_command() {
  local json="$1" perf="$2" guard="$3" summary="$4"
  cat <<EOF
cd backend
TUNELOOP_TEST_DB=$TEST_DB env -u TUNELOOP_TEST_ALLOW_SKIP go test ./... -count=1 -json -timeout 30m -p 1 > '$json' 2> '$json.err'
SUITE_RC=\$?
TUNELOOP_PERF_3339=1 TUNELOOP_TEST_DB=$TEST_DB env -u TUNELOOP_TEST_ALLOW_SKIP go test ./handlers -run '^TestPerf3339FixturePhases\$' -count=1 -v > '$perf' 2>&1
PERF_RC=\$?
TUNELOOP_TEST_DB=$TEST_DB env -u TUNELOOP_TEST_ALLOW_SKIP go test ./handlers -run '^TestTestDBReset' -count=1 -v > '$guard' 2>&1
GUARD_RC=\$?
printf 'SUITE_EXIT=%s\nPERF_EXIT=%s\nGUARD_EXIT=%s\n' "\$SUITE_RC" "\$PERF_RC" "\$GUARD_RC" > '$summary'
[ "\$SUITE_RC" = "0" ] && [ "\$PERF_RC" = "0" ] && [ "\$GUARD_RC" = "0" ]
EOF
}

ensure_fix_run() {
  local json="$WORK_DIR/handlers-fix.jsonl"
  local perf="$WORK_DIR/perf-fix.log"
  local guard="$WORK_DIR/guard-fix.log"
  local summary="$WORK_DIR/fix-summary.txt"
  if jsonl_ok "$json" && grep -q 'PERF339_TOTAL_P50_MS=' "$perf" 2>/dev/null && [ -s "$guard" ]; then
    [ -s "$summary" ] || printf 'SUITE_EXIT=unknown\nPERF_EXIT=unknown\nGUARD_EXIT=unknown\n' > "$summary"
    return 0
  fi
  echo "INFO: running fix-side suite (heavy, ~20 min)" >&2
  run_heavy "$(fix_command "$json" "$perf" "$guard" "$summary")"
}

emit_r2() { # <out-file>
  local json="$WORK_DIR/handlers-fix.jsonl"
  local perf="$WORK_DIR/perf-fix.log"
  local base_perf="$WORK_DIR/perf-base.log"
  local guard="$WORK_DIR/guard-fix.log"
  local before_art="$OUT_DIR/R1-profiling.txt"
  local before_probe=0 after_probe=0 ratio=0 within=0 samples_ok=0
  local before_runtime runtime_after cases_after no_reg=0 suite_ran=0
  local baseline_fails=0 new_fails=0 table_rows=0 consistent=0
  local clears=0 rebuilds=0

  # --- probe-phase p50 (primary gate, Decision Lock D5) ---------------------
  # The reset-path work is the only load-insensitive signal: TRUNCATE dominates
  # `total` server-side and drifts 51%–73% on an unchanged commit.
  if perf_samples_ok "$base_perf"; then
    before_probe="$(probe_sum_from_perf "$base_perf")"
  else
    before_probe="$(probe_sum_from_artifact "$before_art")"
  fi
  before_probe="${before_probe:-0}"
  if perf_samples_ok "$perf"; then
    after_probe="$(probe_sum_from_perf "$perf")"
    samples_ok=1
  fi
  after_probe="${after_probe:-0}"
  ratio="$(ratio_pct "$after_probe" "$before_probe")"
  [ "$samples_ok" = "1" ] && [ "$ratio" -le 20 ] && within=1

  # --- wall clock (secondary gate, after <= before x 1.15) ------------------
  jsonl_ok "$json" || echo "ERROR: fix json log missing/invalid: $json" >&2
  runtime_after="$(handlers_elapsed_sec "$json")"; runtime_after="${runtime_after:-0}"
  cases_after="$(handlers_test_cases "$json")"; cases_after="${cases_after:-0}"
  before_runtime="$(artifact_token "$before_art" HANDLERS_RUNTIME_SEC)"
  if [ -z "$before_runtime" ]; then before_runtime="$(handlers_elapsed_sec "$WORK_DIR/handlers-base.jsonl")"; fi
  before_runtime="${before_runtime:-0}"
  if [ "$runtime_after" -gt 0 ] && [ "$cases_after" -gt 0 ]; then suite_ran=1; fi
  [ "$suite_ran" = "1" ] && [ "$before_runtime" -gt 0 ] &&
    awk -v a="$runtime_after" -v b="$before_runtime" 'BEGIN { exit !(a <= b*1.15) }' && no_reg=1

  # --- differential failures (same shape as pre-ready P5) -------------------
  local base_set="$WORK_DIR/base-failures.tsv" fix_set="$WORK_DIR/fix-failures.tsv"
  suite_failures "$WORK_DIR/handlers-base.jsonl" > "$base_set"
  suite_failures "$json" > "$fix_set"
  baseline_fails="$(wc -l < "$base_set" | tr -d ' ')"
  new_fails="$(comm -13 "$base_set" "$fix_set" | wc -l | tr -d ' ')"

  RESET_TOTAL_MS_AFTER="$(perf_stat "$perf" TOTAL P50)"; RESET_TOTAL_MS_AFTER="${RESET_TOTAL_MS_AFTER:-0}"
  grep -q '^RESET_CLEARS_ROWS=1$' "$guard" 2>/dev/null && clears=1
  grep -q '^RESET_REBUILDS_AFTER_DROP=1$' "$guard" 2>/dev/null && rebuilds=1

  echo "$PROV_LINE"
  echo "# row=R2 deterministic optimisation (per-test reset round trips)"
  echo "RUNNER=$RUNNER"
  echo "TEST_DB=$TEST_DB"
  echo "PROBE_P50_MS_BEFORE=$before_probe"
  echo "PROBE_P50_MS_AFTER=$after_probe"
  echo "PROBE_P50_RATIO_PCT=$ratio"
  echo "PROBE_P50_WITHIN_TARGET=$within"
  echo "PROBE_SAMPLES_OK=$samples_ok"
  echo "RESET_TOTAL_MS_AFTER=$RESET_TOTAL_MS_AFTER"
  echo "HANDLERS_RUNTIME_SEC_AFTER=$runtime_after"
  echo "R2_SUITE_RAN=$suite_ran"
  echo "HANDLERS_NO_REGRESSION=$no_reg"
  echo "BASELINE_FAIL_COUNT=$baseline_fails"
  echo "NEW_FAILURES=$new_fails"
  echo "RESET_CLEARS_ROWS=$clears"
  echo "RESET_REBUILDS_AFTER_DROP=$rebuilds"
  echo
  echo "## Before / after (same node, same command, same branch lineage)"
  echo
  echo "| phase | p50_before_ms | p50_after_ms | p90_before_ms | p90_after_ms |"
  echo "|-------|---------------|--------------|---------------|--------------|"
  local phase rows=0
  for phase in SCHEMA_PROBE EMPTY_PROBE TRUNCATE SEED TOTAL; do
    rows=$((rows + 1))
    printf '| %s | %s | %s | %s | %s |\n' "$phase" \
      "$(perf_stat "$base_perf" "$phase" P50)" \
      "$(perf_stat "$perf" "$phase" P50)" \
      "$(perf_stat "$base_perf" "$phase" P90)" \
      "$(perf_stat "$perf" "$phase" P90)"
  done
  # derived row: the optimised probes only (schema_probe + empty_probe)
  rows=$((rows + 1))
  printf '| PROBE (derived) | %s | %s | - | - |\n' "$before_probe" "$after_probe"
  printf '| suite_total | %s | %s | - | - |\n' "$before_runtime" "$runtime_after"
  echo "R2_PHASE_ROW_COUNT=$rows"
  echo
  echo "## Failure sets (baseline vs fix; IAM-dependent tests time out on this node)"
  echo
  echo "| test | first error |"
  echo "|------|-------------|"
  local pkg test err_line
  while IFS=$'\t' read -r pkg test; do
    [ -n "${test:-}" ] || continue
    err_line="$(first_error_line "$WORK_DIR/handlers-base.jsonl" "$test")"
    printf '| %s | %s |\n' "$test" "$err_line"
    table_rows=$((table_rows + 1))
  done < "$base_set"
  while IFS=$'\t' read -r pkg test; do
    [ -n "${test:-}" ] || continue
    err_line="$(first_error_line "$json" "$test")"
    printf '| %s | %s |\n' "$test" "$err_line"
    table_rows=$((table_rows + 1))
  done < <(comm -13 "$base_set" "$fix_set")
  if [ "$table_rows" = "$baseline_fails" ] && [ "$new_fails" = "0" ]; then consistent=1; fi
  echo "FAILURE_TABLE_ROWS=$table_rows"
  echo "FAILURE_TABLE_CONSISTENT=$consistent"
  echo
  echo "## Guards"
  echo
  echo "| case | result |"
  echo "|------|--------|"
  printf '| TestTestDBResetClearsRows_3339 | %s |\n' "$([ "$clears" = "1" ] && echo PASS || echo FAIL)"
  printf '| TestTestDBResetRebuildsMissingTable_3339 | %s |\n' "$([ "$rebuilds" = "1" ] && echo PASS || echo FAIL)"
}

# ---------------------------------------------------------------------------
# R3 — package-level isolation evaluation (read-only)
# ---------------------------------------------------------------------------
emit_r3() { # <out-file>
  local art="$OUT_DIR/R1-profiling.txt"
  local handlers non serial gain share ceiling readers shared followup

  handlers=0; serial=0
  if [ -s "$art" ]; then
    handlers="$(artifact_token "$art" HANDLERS_RUNTIME_SEC)"; handlers="${handlers:-0}"
    serial="$(awk '
      /^## Package elapsed/ { f=1; next }
      f && /^## / { f=0 }
      f && /^\|/ {
        n=split($0, a, "|")
        if (n >= 3) { v=a[3]; gsub(/ /, "", v); if (v ~ /^[0-9]+$/) s += v }
      }
      END { printf "%d", s+0.5 }' "$art")"
  fi
  [ "$serial" -gt 0 ] || serial="$handlers"
  non=$((serial - handlers))
  [ "$non" -lt 0 ] && non=0
  gain="$(ratio_pct "$non" "$serial")"
  share="$(ratio_pct "$handlers" "$serial")"
  ceiling="$(ceil_div "$handlers" "$(nproc 2>/dev/null || echo 1)")"
  local is_oom=0
  [ "$gain" -ge 10 ] && is_oom=1

  readers="$(grep -rl 'os.Getenv("TUNELOOP_TEST_DB")\|p4Env("TUNELOOP_TEST_DB"' "$REPO_ROOT"/backend/services/*_test.go "$REPO_ROOT"/backend/database/*_test.go 2>/dev/null | wc -l | tr -d ' ')"
  shared=0
  if grep -q 'return "tuneloop"' "$REPO_ROOT/backend/services/testdb_2949_test.go" 2>/dev/null &&
     grep -q 'p4Env("TUNELOOP_TEST_DB", p4Env("TUNELOOP_DB", "tuneloop"))' "$REPO_ROOT/backend/database/tenant_id_p4_batch1_2643_test.go" 2>/dev/null; then
    shared=1
  fi
  followup=0
  if command -v gh >/dev/null 2>&1; then
    local state
    state="$(gh issue view 3340 --json state --jq .state 2>/dev/null || true)"
    [ "$state" = "OPEN" ] && followup=1
  fi

  echo "$PROV_LINE"
  echo "# row=R3 package-level test DB isolation evaluation (read-only)"
  echo "PKG_HANDLERS_SEC=$handlers"
  echo "PKG_NON_HANDLERS_SEC=$non"
  echo "PKG_SERIAL_SUITE_SEC=$serial"
  echo "PKG_HANDLERS_SHARE_PCT=$share"
  echo "PKG_PARALLEL_GAIN_PCT=$gain"
  echo "PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=$is_oom"
  echo "WITHIN_PKG_CEILING_SEC=$ceiling"
  echo "ENV_OVERRIDE_READER_FILES=$readers"
  echo "DEFAULT_DB_NAME_SHARED=$shared"
  echo "FOLLOWUP_ISSUE_EXISTS=$followup"
  echo
  echo "## Sources"
  echo
  echo "- per-package elapsed: \`docs/evidence/$ISSUE/R1-profiling.txt\` (same command shape as \`scripts/gate.sh\`, this node, this branch)"
  echo "- committed batch summaries (aggregate wall clock only): \`docs/evidence/batch/2026-11-26-B/full-gate.txt\`, \`docs/evidence/batch/drift-backfill-1128/full-gate.txt\`"
  echo "- plan-era per-package log path: NOT present in git (only the \`.txt\` summary is committed); per-package numbers are therefore taken from R1"
  echo "- DB-name resolution: \`backend/handlers/main_test.go\`, \`backend/services/testdb_2949_test.go\`, \`backend/database/tenant_id_p4_batch1_2643_test.go\`"
  echo "- \`ENV_OVERRIDE_READER_FILES\` counts the non-handlers resolver definitions (\`serviceTestDBName2949\`, \`p4DSN\`), not every file that forwards the env var into a DSN."
  echo
  echo "## Finding"
  echo
  echo "- Package-level parallelism can only save the non-handlers share (${gain}%), so \`-p > 1\` is not an order-of-magnitude lever."
  echo "- One package alone can use at most ${ceiling}s wall clock on $(nproc) cores even if it were the only package; the ceiling that matters is inside \`tuneloop-backend/handlers\`."
  echo "- \`TUNELOOP_TEST_DB\` is read by the DB-name resolvers of ${readers} non-handlers test packages (\`services\`, \`database\`); without it services/database fall back to the same default name (\`DEFAULT_DB_NAME_SHARED=${shared}\`), which is why \`scripts/gate.sh\` pins \`-p 1\`. Files that merely propagate the env var to a DSN are not counted as resolvers."
  echo "- In-package worker isolation (sharded run DBs) is the only order-of-magnitude path; tracked as #3340."
}

# ---------------------------------------------------------------------------
# R4 — documentation anchors
# ---------------------------------------------------------------------------
emit_r4() { # <out-file>
  local doc="$REPO_ROOT/docs/ops/test-db-lifecycle.md"
  local hits anchor_schema anchor_rtt anchor_follow
  hits="$(grep -cE '^###? .*per-test 重置（#3339）' "$doc" 2>/dev/null || true)"
  hits="${hits:-0}"
  anchor_schema=0; anchor_rtt=0; anchor_follow=0
  if [ "$hits" -ge 1 ]; then
    local body
    body="$(awk '/^###? .*per-test 重置（#3339）/{f=1;next} f&&/^## /{exit} f' "$doc")"
    grep -q 'information_schema' <<<"$body" && anchor_schema=1
    grep -qE '≤ ?8' <<<"$body" && anchor_rtt=1
    grep -q '#3340' <<<"$body" && anchor_follow=1
  fi
  echo "$PROV_LINE"
  echo "# row=R4 operations doc anchors"
  echo "DOC_SECTION_HITS=$hits"
  echo "DOC_ANCHOR_INFORMATION_SCHEMA=$anchor_schema"
  echo "DOC_ANCHOR_RTT_LE_8=$anchor_rtt"
  echo "DOC_ANCHOR_FOLLOWUP=$anchor_follow"
  echo
  echo "| anchor | expected | found |"
  echo "|--------|----------|-------|"
  printf '| section title | 1 | %s |\n' "$hits"
  printf '| information_schema | 1 | %s |\n' "$anchor_schema"
  printf '| round trips ≤ 8 | 1 | %s |\n' "$anchor_rtt"
  printf '| follow-up #3340 | 1 | %s |\n' "$anchor_follow"
}

# ---------------------------------------------------------------------------
# driver
# ---------------------------------------------------------------------------
row_artifact() { # <row> -> artifact path
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-profiling.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-reset-opt.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-isolation-eval.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-doc.txt" ;;
    *) return 2 ;;
  esac
}

render_row() { # <row> — writes the artifact body only (no RESULT line)
  local row="$1" art tmp
  case "$row" in
    r1) art="$OUT_DIR/R1-profiling.txt"; ensure_base_run ;;
    r2) art="$OUT_DIR/R2-reset-opt.txt"; ensure_fix_run ;;
    r3) art="$OUT_DIR/R3-isolation-eval.txt" ;;
    r4) art="$OUT_DIR/R4-doc.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; return 2 ;;
  esac
  tmp="$(mktemp "$WORK_DIR/render-$row.XXXXXX")" || return 2
  # shellcheck disable=SC2064
  case "$row" in
    r1) emit_r1 > "$tmp" ;;
    r2) emit_r2 > "$tmp" ;;
    r3) emit_r3 > "$tmp" ;;
    r4) emit_r4 > "$tmp" ;;
  esac
  local rc=$?
  if [ ! -s "$tmp" ]; then
    rm -f "$tmp"
    echo "ERROR: $row produced an empty artifact" >&2
    return 2
  fi
  mv "$tmp" "$art" || { rm -f "$tmp"; return 2; }
  return "$rc"
}

declare -A ROW_FAILED=()

# --- Rev 4 (audit Round 1, Bug 2): negative control ------------------------
# Renders R1 from deliberately empty inputs and requires the row to go red.
# This is the red half of the red/green proof that the self-check (not the
# contract token list) is what rejects zeroed evidence.
#
# Rev 5 (audit Round 1 follow-up): the proof is appended to the R1 artifact
# inside `<!-- negctl:begin/end -->` markers instead of being written to its own
# file. The Accepted Plan's `### Files` list is frozen and pre-ready P6 rejects
# any changed path it does not declare, so a sibling `R1-selftest-red.md` made
# the gate fail even though the proof itself was correct. The section only
# carries the token-safe `## Self checks` table and the `SELFCHECK:` line, so the
# contract token scan (`NAME=<digits>`) cannot pick up the zeroed values.
negctl_append() {
  local fake="$WORK_DIR/selftest-empty"
  local art="$OUT_DIR/R1-profiling.txt"
  local body="$WORK_DIR/selftest-render.md"
  local block="$WORK_DIR/selftest-block.md"
  local rc verdict
  rm -rf "$fake"; mkdir -p "$fake" || return 2
  git -C "$REPO_ROOT" rev-parse HEAD > "$fake/base.commit"
  : > "$fake/handlers-base.jsonl"
  : > "$fake/perf-base.log"
  VERIFY_3339_INPUT_DIR="$fake" emit_r1 > "$body" 2>/dev/null
  rc=$?
  {
    echo '<!-- negctl:begin -->'
    echo "## Self-check negative control (empty inputs; audit Round 1 Bug 2)"
    echo
    echo 'Reproduce with `bash scripts/verify-3339.sh selftest`: the row body is'
    echo 're-rendered from an empty `go test -json` stream and an empty perf log.'
    echo 'Every zeroed input must stay red even though the contract tokens parse.'
    echo
    sed -n '/^## Self checks$/,/^SELFCHECK_NOTE:/p' "$body"
    echo
    echo "SELFTEST: row exit $rc -> $([ "$rc" -eq 0 ] && echo 'GREEN (unexpected)' || echo 'RED_AS_EXPECTED')"
    echo '<!-- negctl:end -->'
  } > "$block"
  if [ ! -s "$art" ]; then
    echo "ERROR: R1 artifact missing: $art (render r1 first)" >&2
    return 1
  fi
  verdict="$(grep -E '^RESULT: ' "$art" | tail -1)"
  verdict="${verdict:-RESULT: FAIL}"
  awk '
    /^<!-- negctl:begin -->$/ { skip = 1; next }
    /^<!-- negctl:end -->$/   { skip = 0; next }
    skip { next }
    /^RESULT: / { next }
    { print }
  ' "$art" > "$art.new"
  cat "$block" >> "$art.new"
  echo >> "$art.new"
  printf '%s\n' "$verdict" >> "$art.new"
  mv "$art.new" "$art"
  echo "NEGCTL_ARTIFACT=$art"
  echo "NEGCTL_ROW_EXIT=$rc"
  if [ "$rc" -eq 0 ]; then
    echo "SELFTEST: FAIL (empty inputs produced a green row)" >&2
    return 1
  fi
  echo "SELFTEST: PASS (empty inputs produced a red row)"
  return 0
}

overall=0
selftest=0
for row in "${ROWS[@]}"; do
  [ "$row" = "selftest" ] && selftest=1
done
for row in "${ROWS[@]}"; do
  [ "$row" = "selftest" ] && continue
  echo "=== $row ==="
  if ! render_row "$row"; then
    ROW_FAILED["$row"]=1
    overall=1
  fi
done
if [ "$selftest" = "1" ]; then
  echo "=== selftest ==="
  negctl_append || overall=1
fi

# Rev 3 (D12): reconcile once, after every row is on disk. verify_lib_finish
# walks the whole bundle, so a per-row call marks the sibling rows MISS: while
# the bundle is still being written and used to need a second manual pass.
# Rev 4: a row whose own self-check failed stays red even when the contract
# tokens are all present (they are `<n>`-derived, so they cannot catch zeros).
for row in "${ROWS[@]}"; do
  [ "$row" = "selftest" ] && continue
  art="$(row_artifact "$row")" || continue
  [ -s "$art" ] || { echo "ERROR: missing artifact for $row: $art" >&2; overall=1; continue; }
  # drop a stale RESULT line from a previous render before appending the verdict
  case "$(tail -n 1 "$art")" in
    "RESULT: PASS"|"RESULT: FAIL") sed -i '$d' "$art" ;;
  esac
  out="$(verify_lib_finish "$ISSUE" --dir "$OUT_DIR")"; rc=$?
  result_line="$(printf '%s\n' "$out" | tail -1)"
  case "$result_line" in
    "RESULT: PASS"|"RESULT: FAIL") : ;;
    *) result_line="RESULT: FAIL" ;;
  esac
  if [ "${ROW_FAILED[$row]:-0}" = "1" ]; then
    result_line="RESULT: FAIL"
    overall=1
  fi
  printf '%s\n' "$result_line" >> "$art"
  printf '%s\n' "$out"
  echo "ARTIFACT=$art"
  [ "$rc" = "0" ] || overall=1
done

echo "ROWS=${ROWS[*]}"
exit "$overall"
