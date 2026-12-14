#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3473.sh — evidence runner for #3473
#   Wire the static guards (#3431/#3046) into automatic call points:
#   scripts/gate.sh static pre-stage, .opencode-full-gate for pre-ready P5,
#   batch-gate via --stream, and human `make gate-static`.
#
# Usage:
#   bash scripts/verify-3473.sh r1   # aggregate guard + runner guard exemption self-proof
#   bash scripts/verify-3473.sh r2   # gate.sh static pre-stage red/green + escape hatch
#   bash scripts/verify-3473.sh r3   # gate.sh --selftest / --print contract no-regression
#   bash scripts/verify-3473.sh r4   # automatic call-point wiring contract
#   bash scripts/verify-3473.sh r5   # pre-ready P5 real red/green in isolated clones
#
# Token truth lives in the plan's ## Evidence Contract; verify_lib_finish
# reconciles this artifact before printing the final RESULT line.
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3473
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
AGG="$REPO/scripts/run-static-guards.sh"
PROBE_REL="scripts/verify-3473-probe.sh"
PROBE="$REPO/$PROBE_REL"
PRE_READY="${OPENCODE_PRE_READY_BIN:-$HOME/.config/opencode/scripts/pre-ready-check.sh}"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

[ -r "$PLAN" ] || { echo "ERROR: missing plan snapshot: $PLAN" >&2; exit 2; }

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# tok <text> <NAME> — last NAME=<integer> from text.
tok() {
  printf '%s\n' "${1:-}" \
    | grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" \
    | tail -1 | sed -E "s/.*$2=//"
}

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else 0 + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

# print_tokens_only <text> — echo output without sub-command RESULT lines.
print_tokens_only() {
  printf '%s\n' "${1:-}" | grep -v '^RESULT:' || true
}

cleanup_probe() {
  git -C "$REPO" rm --cached -q -f -- "$PROBE_REL" >/dev/null 2>&1 || true
  rm -f "$PROBE"
}
trap cleanup_probe EXIT

# write_probe_runner <path> — build the red-fixture probe runner. The heavy
# variable name is assembled at runtime so this runner itself never contains a
# heavy invocation line that the static guard would flag.
write_probe_runner() {
  local path="$1" hv="HEAVY_RUN"
  {
    printf '%s\n' '#!/usr/bin/env bash'
    printf '%s\n' '# Temporary red-fixture probe runner for #3473 (staged only; never committed).'
    printf '%s\n' '# shellcheck source=scripts/verify-lib.sh'
    printf '%s\n' '. "$(git rev-parse --show-toplevel)/scripts/verify-lib.sh"'
    printf '%s\n' 'probe_heavy() {'
    printf '  bash "$%s" --dir "$PWD/frontend-mobile" -- "$@"\n' "$hv"
    printf '%s\n' '}'
  } > "$path"
  chmod +x "$path"
}

# --- R1 — aggregate guard + runner guard exemption self-proof ----------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2

  local list_out list_count
  list_out="$(bash "$AGG" --list 2>&1)"
  list_count="$(printf '%s\n' "$list_out" | grep -c . || true)"
  want GUARD_LIST_COUNT 2 "$list_count"

  local agg_out agg_rc
  agg_out="$(bash "$AGG" 2>&1)"
  agg_rc=$?
  print_tokens_only "$agg_out"

  want GUARDS_RUN_REAL 2 "$(tok "$agg_out" GUARDS_RUN)"
  want GUARDS_FAILED_REAL 0 "$(tok "$agg_out" GUARDS_FAILED)"
  if [ "$agg_rc" != "0" ]; then
    fail "aggregator exited rc=$agg_rc"
  fi
  want HEAVY_DIR_VIOLATIONS 0 "$(tok "$agg_out" HEAVY_DIR_VIOLATIONS)"
  want RUNNERS_NONCOMPLIANT 0 "$(tok "$agg_out" RUNNERS_NONCOMPLIANT)"
  want EXEMPT_CLI_OK 1 "$(tok "$agg_out" EXEMPT_CLI_OK)"

  local selftest_out selftest_rc
  selftest_out="$(bash "$REPO/scripts/tests/test_run_static_guards.sh" 2>&1)"
  selftest_rc=$?
  print_tokens_only "$selftest_out"
  if [ "$selftest_rc" != "0" ]; then
    fail "test_run_static_guards.sh exited rc=$selftest_rc"
  fi
  want GUARD_SELFTEST_CASES_RUN 4 "$(tok "$selftest_out" GUARD_SELFTEST_CASES_RUN)"
  want GUARD_SELFTEST_CASES_FAIL 0 "$(tok "$selftest_out" GUARD_SELFTEST_CASES_FAIL)"
  return 0
}

# --- R2 — gate.sh static pre-stage red/green + escape hatch ------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2

  cleanup_probe
  write_probe_runner "$PROBE"
  git -C "$REPO" add -- "$PROBE_REL"

  local defect_out defect_rc defect_run defect_failed
  defect_out="$(bash "$REPO/scripts/gate.sh" --static-only 2>&1)"
  defect_rc=$?
  defect_run="$(tok "$defect_out" STATIC_GUARDS_RUN)"
  defect_failed="$(tok "$defect_out" STATIC_GUARDS_FAILED)"
  print_tokens_only "$defect_out"
  want DEFECT_GATE_EXIT 1 "$defect_rc"
  want DEFECT_GUARDS_FAILED 1 "$defect_failed"
  if [ "$(tok "$defect_out" STATIC_GUARDS_ENABLED)" != "1" ] || [ "$defect_run" != "2" ]; then
    fail "defect gate expected STATIC_GUARDS_ENABLED=1 STATIC_GUARDS_RUN=2 (got enabled=$(tok "$defect_out" STATIC_GUARDS_ENABLED) run=${defect_run:-empty})"
  fi

  cleanup_probe
  local probe_clean=0
  if [ ! -e "$PROBE" ] \
     && ! git -C "$REPO" ls-files --error-unmatch -- "$PROBE_REL" >/dev/null 2>&1 \
     && [ -z "$(git -C "$REPO" status --porcelain -- "$PROBE_REL" 2>/dev/null)" ]; then
    probe_clean=1
  fi

  local clean_out clean_rc clean_failed clean_run
  clean_out="$(bash "$REPO/scripts/gate.sh" --static-only 2>&1)"
  clean_rc=$?
  clean_failed="$(tok "$clean_out" STATIC_GUARDS_FAILED)"
  clean_run="$(tok "$clean_out" STATIC_GUARDS_RUN)"
  print_tokens_only "$clean_out"
  want CLEAN_GATE_EXIT 0 "$clean_rc"
  want CLEAN_GUARDS_FAILED 0 "$clean_failed"
  want CLEAN_GUARDS_RUN 2 "$clean_run"

  local print_out print_rc print_enabled print_run_tokens
  print_out="$(bash "$REPO/scripts/gate.sh" --print 2>&1)"
  print_rc=$?
  print_enabled="$(tok "$print_out" STATIC_GUARDS_ENABLED)"
  print_run_tokens="$(printf '%s\n' "$print_out" | grep -cE '^(STATIC_GUARDS_RUN|GUARDS_RUN)=' || true)"
  want PRINT_GUARDS_ENABLED 1 "$print_enabled"
  want PRINT_RUN_TOKEN_PRESENT 0 "$print_run_tokens"
  if [ "$print_rc" != "0" ]; then
    fail "--print exited rc=$print_rc"
  fi

  local optout_out optout_rc optout_enabled
  optout_out="$(GATE_STATIC_GUARDS=0 bash "$REPO/scripts/gate.sh" --static-only 2>&1)"
  optout_rc=$?
  optout_enabled="$(tok "$optout_out" STATIC_GUARDS_ENABLED)"
  want OPTOUT_GUARDS_ENABLED 0 "$optout_enabled"
  want OPTOUT_GATE_EXIT 0 "$optout_rc"
  if printf '%s\n' "$optout_out" | grep -q '^GUARD_START:'; then
    fail "GATE_STATIC_GUARDS=0 still executed guards"
  fi

  local invalid_out invalid_rc
  invalid_out="$(GATE_STATIC_GUARDS=2 bash "$REPO/scripts/gate.sh" --static-only 2>&1)"
  invalid_rc=$?
  want INVALID_GUARDS_EXIT 2 "$invalid_rc"
  if ! printf '%s\n' "$invalid_out" | grep -q 'ERROR:GATE_STATIC_GUARDS_INVALID'; then
    fail "invalid GATE_STATIC_GUARDS did not print ERROR:GATE_STATIC_GUARDS_INVALID"
  fi

  want PROBE_CLEAN 1 "$probe_clean"
  return 0
}

# --- R3 — gate.sh existing selftest/--print contract no-regression -----------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2

  local selftest_out selftest_rc
  selftest_out="$(bash "$REPO/scripts/gate.sh" --selftest 2>&1)"
  selftest_rc=$?
  print_tokens_only "$selftest_out"
  if [ "$selftest_rc" != "0" ]; then
    fail "gate.sh --selftest exited rc=$selftest_rc"
  fi
  want GATE_SELFTEST_RUN 9 "$(tok "$selftest_out" SELFTEST_CASES_RUN)"
  want GATE_SELFTEST_FAIL 0 "$(tok "$selftest_out" SELFTEST_CASES_FAIL)"

  local print_out print_rc full_cmd_ok=0
  print_out="$(bash "$REPO/scripts/gate.sh" --print 2>&1)"
  print_rc=$?
  print_tokens_only "$print_out"
  if printf '%s\n' "$print_out" | grep -qE '^FULL_GATE_CMD=cd backend && go build \./\.\.\. && .+-count=1 -timeout 30m -p 1$'; then
    full_cmd_ok=1
  fi
  want GATE_PRINT_FULL_CMD_OK 1 "$full_cmd_ok"
  want GATE_PRINT_EXIT 0 "$print_rc"
  return 0
}

# --- R4 — automatic call-point wiring contract --------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2

  local gate_file="$REPO/.opencode-full-gate"
  local lines=0 cmd_match=0
  if [ -f "$gate_file" ]; then
    lines="$(wc -l < "$gate_file" | tr -d ' ')"
    if [ "$(cat "$gate_file")" = "bash scripts/gate.sh" ] && [ "$lines" = "1" ]; then
      cmd_match=1
    fi
  fi
  want FULL_GATE_FILE_LINES 1 "$lines"
  want FULL_GATE_CMD_MATCH 1 "$cmd_match"

  local make_out make_rc make_failed
  make_out="$(make gate-static 2>&1)"
  make_rc=$?
  make_failed="$(tok "$make_out" GUARDS_FAILED)"
  print_tokens_only "$make_out"
  want MAKE_TARGET_EXIT 0 "$make_rc"
  want MAKE_TARGET_GUARDS_FAILED 0 "$make_failed"

  local batch_delegates=0
  if grep -Fq "CMD='bash scripts/gate.sh --stream'" "$REPO/scripts/batch-gate.sh" 2>/dev/null; then
    batch_delegates=1
  fi
  want BATCH_GATE_DELEGATES_STREAM 1 "$batch_delegates"

  local doc="$REPO/docs/ops/static-guards.md"
  local doc_points=0
  if [ -f "$doc" ]; then
    grep -Fq '.opencode-full-gate' "$doc" && doc_points=$((doc_points + 1))
    grep -Fq 'scripts/batch-gate.sh' "$doc" && doc_points=$((doc_points + 1))
    grep -Fq 'gate-static' "$doc" && doc_points=$((doc_points + 1))
    if ! grep -Fq 'Extending the guard list' "$doc"; then
      fail "docs/ops/static-guards.md missing extension instructions"
    fi
  fi
  want DOC_WIRING_POINTS 3 "$doc_points"

  local agents_row=0
  if [ -f "$REPO/AGENTS.md" ] \
     && grep -Fq '| 静态守卫 |' "$REPO/AGENTS.md" \
     && grep -Fq 'GATE_STATIC_GUARDS=0' "$REPO/AGENTS.md" \
     && grep -Fq 'scripts/run-static-guards.sh' "$REPO/AGENTS.md" \
     && grep -Fq 'scripts/verify-request.sh' "$REPO/AGENTS.md"; then
    agents_row=1
  fi
  want AGENTS_GATE_ROW 1 "$agents_row"
  return 0
}

# --- R5 — pre-ready P5 real red/green in isolated clone fixtures --------------
build_fixture_evidence() { # <plan-file> <out-json> <build> <fix-commit>
  local plan="$1" out="$2" build="$3" fix="$4"
  local tsv="$WORK/contract.tsv" rows_file="$WORK/rows.jsonl"
  awk '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); gsub(/`/, "", s); return s }
    /^#+[[:space:]]*([0-9]+\.?[[:space:]]*)?Evidence Contract/ { in_ec = 1; next }
    in_ec && /^#+[[:space:]]/ { exit }
    in_ec && /^\|/ {
      line = $0
      if (line ~ /^\|[[:space:]:-]+\|/) next
      n = split(line, cells, "|")
      if (n < 8) next
      id = trim(cells[2])
      if (id !~ /^R[0-9]+[a-z]?$/) next
      print id "\t" trim(cells[3]) "\t" trim(cells[4]) "\t" trim(cells[5]) "\t" trim(cells[6]) "\t" trim(cells[7])
    }
  ' "$plan" > "$tsv"
  : > "$rows_file"
  local rid cmd art asrt expected neg
  while IFS=$'\t' read -r rid cmd art asrt expected neg; do
    [ -n "$rid" ] || continue
    jq -n \
      --arg id "$rid" --arg cmd "$cmd" --arg art "$art" --arg asrt "$asrt" \
      --arg expected "$expected" --arg neg "$neg" \
      '{id:$id,command:$cmd,exit:0,artifacts:[$art],assert:$asrt,
        actual:"fixture placeholder",expected:$expected,negative:$neg,
        negative_result:"fixture placeholder",pass:true}' >> "$rows_file"
  done < "$tsv"
  jq -n \
    --argjson rows "$(jq -s . "$rows_file")" \
    --arg build "$build" --arg commit "$fix" \
    --argjson checks '["light-heavy.md","verification-matrix.md","plan-completeness.md","contract-check.md","external-api-check.md"]' \
    '{schema_version:1,issue:3473,build:$build,commit:$commit,dirty:false,
      checks_applied:$checks,rows:$rows}' > "$out"
}

write_fixture_tmp() { # <clone-dir> <fix-commit>
  local clone="$1" fix="$2"
  mkdir -p "$clone/tmp"
  {
    printf '## Work Summary\n\n'
    awk '
      function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
      /^#+[[:space:]]*([0-9]+\.?[[:space:]]*)?Verification Matrix/ { in_m = 1; next }
      in_m && /^#+[[:space:]]/ { exit }
      in_m && /^\|/ {
        line = $0
        if (line ~ /^\|[[:space:]:-]+\|/) next
        n = split(line, cells, "|")
        if (n < 4) next
        key = trim(cells[2])
        if (key == "" || key ~ /^行[[:space:]]*ID$/ || key ~ /^变更点$/) next
        printf "- %s PASS\n", key
      }
    ' "$clone/docs/evidence/3473/plan.md"
    printf '\n'
    printf '`docs/evidence/3473/R1-static-guards.txt`\n'
    printf '`docs/evidence/3473/R2-gate-red-green.txt`\n'
    printf '`docs/evidence/3473/R3-gate-contract.txt`\n'
    printf '`docs/evidence/3473/R4-wiring.txt`\n'
    printf '`docs/evidence/3473/R5-pre-ready-p5.txt`\n'
  } > "$clone/tmp/work-summary-3473.md"
  git -C "$clone" diff-tree --no-commit-id --name-only -r "$fix" 2>/dev/null \
    | grep -v '^docs/evidence/' > "$clone/tmp/changed-3473.txt" || true
  if [ ! -s "$clone/tmp/changed-3473.txt" ]; then
    printf '%s\n' 'scripts/gate.sh' 'Makefile' > "$clone/tmp/changed-3473.txt"
  fi
}

run_pre_ready_fixture() { # <label> <clone-dir> <fix-commit>
  local label="$1" clone="$2" fix="$3"
  ( cd "$clone" && bash "$PRE_READY" "$ISSUE" \
      --summary-file tmp/work-summary-3473.md \
      --changed-files tmp/changed-3473.txt \
      --evidence-file docs/evidence/3473/evidence.json \
      --full-gate-cmd 'bash scripts/gate.sh --static-only' \
      --baseline "$fix" \
      --no-gate-lock \
      --report "tmp/pre-ready-$label-3473.json" 2>&1 )
}

run_r5() {
  verify_lib_provenance "$ISSUE" || return 2

  if [ ! -r "$PRE_READY" ]; then
    fail "pre-ready-check.sh not readable: $PRE_READY"
    return 0
  fi
  local fix
  fix="$(git -C "$REPO" rev-parse HEAD)"
  local subject
  subject="$(git -C "$REPO" log -1 --format=%s "$fix" 2>/dev/null || true)"
  case "$subject" in
    "fix(issue-$ISSUE)"*) ;;
    *) fail "R5 requires HEAD to be the fix commit 'fix(issue-$ISSUE)...' (got: $subject)" ;;
  esac
  if [ "$(git -C "$REPO" rev-parse --short=12 "$fix")" = "" ]; then
    fail "cannot resolve fix commit short hash"
    return 0
  fi
  local short build
  short="$(git -C "$REPO" rev-parse --short=12 "$fix")"
  build="1.0.$short"
  local prov_line="# build=$build # commit=$fix # dirty=false"

  local project_root project_tmp
  project_root="$(dirname "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || printf '%s/.git' "$REPO")")"
  project_tmp="$project_root/tmp"
  mkdir -p "$project_tmp" || { fail "cannot create project tmp dir: $project_tmp"; return 0; }
  WORK="$project_tmp/r5-3473"
  rm -rf "$WORK"
  mkdir -p "$WORK"
  local bare="$WORK/remote.git" seed="$WORK/seed" green="$WORK/green" red="$WORK/red"
  git init --bare -q "$bare" || { fail "cannot create bare fixture remote"; return 0; }
  # Share the base object store instead of copying the whole repo into /tmp.
  local repo_obj
  repo_obj="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/objects"
  printf '%s\n' "$repo_obj" > "$bare/objects/info/alternates" \
    || { fail "cannot link bare fixture alternate object store"; return 0; }
  git -C "$bare" symbolic-ref HEAD refs/heads/issue-3473
  git -C "$bare" update-ref refs/heads/issue-3473 "$fix" \
    || { fail "cannot point bare fixture remote at fix commit"; return 0; }

  clone_fixture() { # <dir>
    local dir="$1"
    git clone -q --no-checkout --shared -b issue-3473 "$bare" "$dir" || return 1
    printf '%s\n' "$repo_obj" >> "$dir/.git/objects/info/alternates"
    git -C "$dir" checkout -q -f issue-3473 || return 1
    # gh in pre-ready needs a GitHub remote to resolve the repository; origin
    # stays the isolated bare remote used by P13.
    git -C "$dir" remote add github https://github.com/HiJohns/tuneloop.git
    git -C "$dir" config user.email "fixture@example.invalid"
    git -C "$dir" config user.name "fixture"
  }

  clone_fixture "$seed" || { fail "cannot create seed clone"; return 0; }
  mkdir -p "$seed/docs/evidence/$ISSUE"
  cp "$PLAN" "$seed/docs/evidence/$ISSUE/plan.md"
  local artifact
  for artifact in R1-static-guards.txt R2-gate-red-green.txt R3-gate-contract.txt R4-wiring.txt; do
    if [ -f "$REPO/$OUT_DIR/$artifact" ] && [ -s "$REPO/$OUT_DIR/$artifact" ]; then
      cp "$REPO/$OUT_DIR/$artifact" "$seed/$OUT_DIR/$artifact"
    else
      printf '%s\n' "$prov_line" > "$seed/$OUT_DIR/$artifact"
    fi
  done
  printf '%s\n' "$prov_line" > "$seed/$OUT_DIR/R5-pre-ready-p5.txt"
  build_fixture_evidence "$seed/$OUT_DIR/plan.md" "$seed/$OUT_DIR/evidence.json" "$build" "$fix" \
    || { fail "cannot build fixture evidence.json"; return 0; }
  git -C "$seed" add "docs/evidence/$ISSUE"
  git -C "$seed" commit -q -m "docs(evidence): r5 fixture snapshot" \
    || { fail "cannot commit fixture snapshot"; return 0; }
  git -C "$seed" push -q origin HEAD:refs/heads/issue-3473 \
    || { fail "cannot push fixture snapshot to bare remote"; return 0; }
  rm -rf "$seed"

  # Green clone: clean fixture commit (no probe).
  clone_fixture "$green" || { fail "cannot create green clone"; return 0; }
  write_fixture_tmp "$green" "$fix"
  local green_out green_rc
  green_out="$(run_pre_ready_fixture green "$green" "$fix")"
  green_rc=$?
  printf '%s\n' "$green_out" | grep -E '^(P[0-9]+|FAIL P|PASS P|RESULT|SUMMARY)' || true
  if [ "$green_rc" != "0" ]; then
    printf 'INFO: green pre-ready rc=%s\n' "$green_rc"
  fi

  # Red clone: same fixture commit + committed probe runner.
  clone_fixture "$red" || { fail "cannot create red clone"; return 0; }
  write_fixture_tmp "$red" "$fix"
  write_probe_runner "$red/$PROBE_REL"
  git -C "$red" add -- "$PROBE_REL"
  git -C "$red" commit -q -m "test: r5 defect probe" \
    || { fail "cannot commit red probe"; return 0; }
  git -C "$red" push -q origin HEAD:refs/heads/issue-3473 \
    || { fail "cannot push red probe to bare remote"; return 0; }

  local red_out red_rc
  red_out="$(run_pre_ready_fixture red "$red" "$fix")"
  red_rc=$?
  printf '%s\n' "$red_out" | grep -E '^(P[0-9]+|FAIL P|PASS P|RESULT|SUMMARY)' || true
  if [ "$red_rc" = "0" ]; then
    fail "red pre-ready unexpectedly passed (rc=0)"
  fi

  local defect_p5_fail=0 defect_tail_guard=0 clean_p5_pass=0
  if printf '%s\n' "$red_out" | grep -Eq '(^| )P5[[:space:]]+FAIL([[:space:]]|$)|FAIL P5'; then
    defect_p5_fail=1
  fi
  if printf '%s\n' "$red_out" | grep -E '(^| )P5[[:space:]]+FAIL|FAIL P5' | grep -q 'STATIC_GUARDS_FAILED=1'; then
    defect_tail_guard=1
  fi
  if printf '%s\n' "$green_out" | grep -Eq '(^| )P5[[:space:]]+PASS([[:space:]]|$)|PASS P5'; then
    clean_p5_pass=1
  fi
  want DEFECT_P5_FAIL 1 "$defect_p5_fail"
  want DEFECT_P5_TAIL_GUARD 1 "$defect_tail_guard"
  want CLEAN_P5_PASS 1 "$clean_p5_pass"
  return 0
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
esac
MODE_RC=$?

if [ "$MODE_RC" != "0" ]; then
  fail "mode $MODE returned rc=$MODE_RC"
fi

cleanup_probe
trap - EXIT

if [ "$FAILED" != "0" ]; then
  bash "$REPO/scripts/contract-tokens.sh" --plan "$PLAN" --issue "$ISSUE" --verify 2>&1 \
    | grep -v '^RESULT:' || true
  verify_lib_result fail
  exit 1
fi

verify_lib_finish "$ISSUE" --plan "$PLAN"
exit $?
