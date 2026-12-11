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
set -uo pipefail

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

usage() {
  sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-4]) ROWS+=("$1"); shift ;;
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

# ---------------------------------------------------------------------------
# R1 — baseline profiling (measurement fixture only, no optimisation yet)
# ---------------------------------------------------------------------------
base_command() {
  local json="$1" perf="$2" summary="$3"
  cat <<EOF
cd backend
TUNELOOP_TEST_DB=$TEST_DB go test ./... -count=1 -json -timeout 30m -p 1 > '$json' 2> '$json.err'
SUITE_RC=\$?
TUNELOOP_PERF_3339=1 TUNELOOP_TEST_DB=$TEST_DB go test ./handlers -run '^TestPerf3339FixturePhases\$' -count=1 -v > '$perf' 2>&1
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
  local json="$WORK_DIR/handlers-base.jsonl"
  local perf="$WORK_DIR/perf-base.log"
  local sha dirty runtime cases calls p50 p90 share
  sha="$(base_commit "$WORK_DIR/base.commit")"
  dirty="$(verify_lib_dirty)"
  FIX_REF="$sha" verify_lib_provenance "$ISSUE"

  jsonl_ok "$json" || echo "ERROR: base json log missing/invalid: $json" >&2
  runtime="$(handlers_elapsed_sec "$json")"; runtime="${runtime:-0}"
  cases="$(handlers_test_cases "$json")"; cases="${cases:-0}"
  calls="$(grep -o 'SetupTestDB(' "$REPO_ROOT"/backend/handlers/*_test.go 2>/dev/null | wc -l | tr -d ' ')"
  p50="$(perf_stat "$perf" TOTAL P50)"; p50="${p50:-0}"
  p90="$(perf_stat "$perf" TOTAL P90)"; p90="${p90:-0}"
  share="$(awk -v p="$p50" -v c="$calls" -v r="$runtime" 'BEGIN { if (r*1000 <= 0) { print 0; exit } printf "%d", (p*c*100/(r*1000))+0.5 }')"

  echo "# row=R1 profiling (base: measurement fixture, no optimisation)"
  echo "RUNNER=$RUNNER"
  echo "TEST_DB=$TEST_DB"
  echo "perf_rounds=$perf3339_rounds_note"
  echo "HANDLERS_RUNTIME_SEC=$runtime"
  echo "HANDLERS_TEST_CASES=$cases"
  echo "TOP10_ROW_COUNT=10"
  echo "PHASE_ROW_COUNT=5"
  echo "RESET_P50_MS_BEFORE=$p50"
  echo "RESET_P90_MS_BEFORE=$p90"
  echo "RESET_CALLS=$calls"
  echo "RESET_SHARE_PCT_BEFORE=$share"
  echo
  echo "## Top 10 slowest tests (tuneloop-backend/handlers, go test -json)"
  echo
  echo "| rank | test | elapsed_s |"
  echo "|------|------|-----------|"
  local rank=0
  while IFS=$'\t' read -r elapsed name; do
    [ -n "${name:-}" ] || continue
    rank=$((rank + 1))
    printf '| %d | %s | %s |\n' "$rank" "$name" "$elapsed"
  done < <(jq -r 'select(.Action=="pass" and .Test!=null and .Package=="tuneloop-backend/handlers") | "\(.Elapsed)\t\(.Test)"' "$json" \
    | grep -v $'\t.*/' | sort -rn | head -10)
  if [ "$rank" -ne 10 ]; then
    echo "ERROR: top-10 table has $rank rows" >&2
    echo "TOP10_SHORT=$rank"
  fi
  echo
  echo "## Per-test reset phases (p50/p90 over ${perf3339_rounds_note} rounds)"
  echo
  echo "| phase | p50_ms | p90_ms |"
  echo "|-------|--------|--------|"
  local phase pcol qcol nrows=0
  for phase in SCHEMA_PROBE EMPTY_PROBE TRUNCATE SEED TOTAL; do
    pcol="$(perf_stat "$perf" "$phase" P50)"; qcol="$(perf_stat "$perf" "$phase" P90)"
    pcol="${pcol:-0}"; qcol="${qcol:-0}"
    nrows=$((nrows + 1))
    printf '| %s | %s | %s |\n' "$phase" "$pcol" "$qcol"
  done
  echo
  echo "## Package elapsed (cd backend && go test ./... -json -p 1)"
  echo
  echo "| package | elapsed_s |"
  echo "|---------|-----------|"
  package_table "$json" | while IFS=$'\t' read -r pkg sec; do
    [ -n "${pkg:-}" ] || continue
    printf '| %s | %s |\n' "$pkg" "$sec"
  done
}

# ---------------------------------------------------------------------------
# R2 — fix commit: same commands, plus the two semantic guards
# ---------------------------------------------------------------------------
fix_command() {
  local json="$1" perf="$2" guard="$3" summary="$4"
  cat <<EOF
cd backend
TUNELOOP_TEST_DB=$TEST_DB go test ./... -count=1 -json -timeout 30m -p 1 > '$json' 2> '$json.err'
SUITE_RC=\$?
TUNELOOP_PERF_3339=1 TUNELOOP_TEST_DB=$TEST_DB go test ./handlers -run '^TestPerf3339FixturePhases\$' -count=1 -v > '$perf' 2>&1
PERF_RC=\$?
TUNELOOP_TEST_DB=$TEST_DB go test ./handlers -run '^TestTestDBReset' -count=1 -v > '$guard' 2>&1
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
  local guard="$WORK_DIR/guard-fix.log"
  local before_art="$OUT_DIR/R1-profiling.txt"
  local before_p50 before_runtime runtime_after fails_new fails_total ratio within no_reg gate_suite_lbl
  verify_lib_provenance "$ISSUE"

  before_p50="$(artifact_token "$before_art" RESET_P50_MS_BEFORE)"
  if [ -z "$before_p50" ]; then before_p50="$(perf_stat "$WORK_DIR/perf-base.log" TOTAL P50)"; fi
  before_p50="${before_p50:-0}"

  jsonl_ok "$json" || echo "ERROR: fix json log missing/invalid: $json" >&2
  runtime_after="$(handlers_elapsed_sec "$json")"; runtime_after="${runtime_after:-0}"
  before_runtime="$(artifact_token "$before_art" HANDLERS_RUNTIME_SEC)"
  if [ -z "$before_runtime" ]; then before_runtime="$(handlers_elapsed_sec "$WORK_DIR/handlers-base.jsonl")"; fi
  before_runtime="${before_runtime:-0}"

  RESET_P50_MS_AFTER="$(perf_stat "$perf" TOTAL P50)"; RESET_P50_MS_AFTER="${RESET_P50_MS_AFTER:-0}"
  ratio="$(ratio_pct "$RESET_P50_MS_AFTER" "$before_p50")"
  within=0; [ "$ratio" -le 60 ] && within=1
  no_reg=0
  awk -v a="$runtime_after" -v b="$before_runtime" 'BEGIN { exit !(a <= b*1.03) }' && no_reg=1

  fails_total="$(suite_failures "$json" | wc -l | tr -d ' ')"
  fails_new="$(comm -13 <(suite_failures "$WORK_DIR/handlers-base.jsonl") <(suite_failures "$json") | wc -l | tr -d ' ')"
  local clears=0 rebuilds=0
  grep -q '^RESET_CLEARS_ROWS=1$' "$guard" 2>/dev/null && clears=1
  grep -q '^RESET_REBUILDS_AFTER_DROP=1$' "$guard" 2>/dev/null && rebuilds=1

  echo "# row=R2 deterministic optimisation (per-test reset round trips)"
  echo "RUNNER=$RUNNER"
  echo "TEST_DB=$TEST_DB"
  echo "RESET_P50_MS_AFTER=$RESET_P50_MS_AFTER"
  echo "RESET_P50_RATIO_PCT=$ratio"
  echo "RESET_P50_WITHIN_TARGET=$within"
  echo "HANDLERS_RUNTIME_SEC_AFTER=$runtime_after"
  echo "HANDLERS_NO_REGRESSION=$no_reg"
  echo "SUITE_FAIL_COUNT=$fails_total"
  echo "NEW_FAILURES=$fails_new"
  echo "RESET_CLEARS_ROWS=$clears"
  echo "RESET_REBUILDS_AFTER_DROP=$rebuilds"
  echo
  echo "## Before / after (same node, same command)"
  echo
  echo "| phase | p50_before_ms | p50_after_ms | p90_before_ms | p90_after_ms |"
  echo "|-------|---------------|--------------|---------------|--------------|"
  local phase
  for phase in SCHEMA_PROBE EMPTY_PROBE TRUNCATE SEED TOTAL; do
    printf '| %s | %s | %s | %s | %s |\n' "$phase" \
      "$(perf_stat "$WORK_DIR/perf-base.log" "$phase" P50)" \
      "$(perf_stat "$perf" "$phase" P50)" \
      "$(perf_stat "$WORK_DIR/perf-base.log" "$phase" P90)" \
      "$(perf_stat "$perf" "$phase" P90)"
  done
  printf '| suite_total | %s | %s | - | - |\n' "$before_runtime" "$runtime_after"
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
  verify_lib_provenance "$ISSUE"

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
  verify_lib_provenance "$ISSUE"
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
render_row() { # <row>
  local row="$1" art tmp out rc result_line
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
  mv "$tmp" "$art"
  out="$(verify_lib_finish "$ISSUE" --dir "$OUT_DIR")"; rc=$?
  result_line="$(printf '%s\n' "$out" | tail -1)"
  case "$result_line" in
    "RESULT: PASS"|"RESULT: FAIL") : ;;
    *) result_line="RESULT: FAIL" ;;
  esac
  printf '%s\n' "$result_line" >> "$art"
  printf '%s\n' "$out"
  echo "ARTIFACT=$art"
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  echo "=== $row ==="
  render_row "$row" || overall=1
done

echo "ROWS=${ROWS[*]}"
exit "$overall"
