# selftest: negative control for the R1 self-check (#3339 audit Round 1, Bug 2)
# inputs: empty go-test json + empty perf log (no suite was run)
# this file is NOT an evidence artifact; it records the red half of the proof

ERROR: base json log missing/invalid: /home/coder/worktrees/tuneloop/wt-3339/tmp/3339/selftest-empty/handlers-base.jsonl
# build=1.0.7b0c1ab265ea # commit=7b0c1ab265ea9b0d3e725590e149ff7c32ba4553 # dirty=false
# row=R1 profiling (base: measurement fixture, no optimisation)
RUNNER=gate-run
TEST_DB=tuneloop_test_3339
perf_rounds=20
MEASURED_AT_COMMIT=7b0c1ab265ea9b0d3e725590e149ff7c32ba4553
BASE_MEASURED_AT_MATCH=0
BASE_PREDATES_OPTIMISATION=0
MEASURED_AT_COMMIT_IS_ANCESTOR=1
HANDLERS_RUNTIME_SEC=0
HANDLERS_TEST_CASES=0
TOP10_ROW_COUNT=0
PHASE_ROW_COUNT=0
RESET_P50_MS_BEFORE=0
RESET_P90_MS_BEFORE=0
RESET_CALLS=687
RESET_SHARE_PCT_BEFORE=0

## Self checks

| check | expected | observed | verdict |
|-------|----------|----------|---------|
| test cases | > 0 | 0 | FAIL |
| handlers wall clock (s) | > 0 | 0 | FAIL |
| reset p50/p90 (ms) | > 0 | 0 / 0 | FAIL |
| setup call sites | > 0 | 687 | PASS |
| top-10 rows | 10 | 0 | FAIL |
| phase rows | 5 | 0 | FAIL |

SELFCHECK: FAIL phase_schema_probe_missing,phase_empty_probe_missing,phase_truncate_missing,phase_seed_missing,phase_total_missing,test_cases_zero,runtime_zero,reset_p50_zero,reset_p90_zero,top10_rows=0,phase_rows=0
SELFCHECK_NOTE: zeroed/missing inputs are treated as a red row, not a green one

## Top 10 slowest tests (tuneloop-backend/handlers, go test -json)

| rank | test | elapsed_s |
|------|------|-----------|
| - | (no passing test events in the input) | - |

## Per-test reset phases (p50/p90 over 20 rounds)

| phase | p50_ms | p90_ms |
|-------|--------|--------|
| SCHEMA_PROBE | 0 | 0 |
| EMPTY_PROBE | 0 | 0 |
| TRUNCATE | 0 | 0 |
| SEED | 0 | 0 |
| TOTAL | 0 | 0 |

## Package elapsed (cd backend && go test ./... -json -p 1)

| package | elapsed_s |
|---------|-----------|

SELFTEST_ROW_EXIT=1
SELFTEST_VERDICT=RED_AS_EXPECTED
