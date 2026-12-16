#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3201.sh — evidence runner for #3201
#   Make `backend/scripts/setup_test_data.sh` and `scripts/verify_auth_issue.py`
#   portable (derive paths from their own location) so the host-local path
#   localization tool (`filter.ken`) has no remaining object in the repository.
#
# Usage: bash scripts/verify-3201.sh <all|r1|r2|r3|r4|r5>
#   all → regenerate every artifact, reconcile once (use this first)
#   rN  → regenerate artifact N; when another artifact is still missing the
#         runner regenerates the full set as well (every contract command works
#         standalone, and the reconcile always covers all rows — fail-closed)
#
# Artifacts (repository-visible, one per contract row):
#   docs/evidence/3201/R1-portability-scan.txt   home-literal scan (worktree + HEAD blob)
#   docs/evidence/3201/R2-setup-help.txt         setup_test_data.sh --help
#   docs/evidence/3201/R3-verify-auth-help.txt   verify_auth_issue.py --help
#   docs/evidence/3201/R4-home-probe.txt         HOME=/tmp/probe-home probe
#   docs/evidence/3201/R5-syntax-smoke.txt       bash -n + compile() + runner adoption delta
#
# Conventions (#3046):
#   * first line provenance (`verify_lib_provenance`), last line `RESULT: ...`
#     from `verify_lib_finish` (contract tokens are reconciled against the
#     plan's `## Evidence Contract`, the single source of the token set).
#   * read-only, second-scale commands only: no go/npm/make, no host heavy lock.
#   * no `__pycache__` (compile() instead of py_compile), scratch files in tmp/.
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="cba560fac649964662d25564262237a8c867120e"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  all|r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$ROOT" || exit 2

ISSUE=3201
EDIR="docs/evidence/$ISSUE"
SHELL_FILE="backend/scripts/setup_test_data.sh"
PY_FILE="scripts/verify_auth_issue.py"
SQL_FILE="backend/scripts/init_test_data.sql"
GO_FILE="backend/scripts/init_test_data.go"
PROBE_HOME="/tmp/probe-home"

ART_R1="$EDIR/R1-portability-scan.txt"
ART_R2="$EDIR/R2-setup-help.txt"
ART_R3="$EDIR/R3-verify-auth-help.txt"
ART_R4="$EDIR/R4-home-probe.txt"
ART_R5="$EDIR/R5-syntax-smoke.txt"
ALL_ARTS=("$ART_R1" "$ART_R2" "$ART_R3" "$ART_R4" "$ART_R5")

mkdir -p "$EDIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

for f in "$SHELL_FILE" "$PY_FILE"; do
  [ -f "$f" ] || { echo "ERROR: missing $f" >&2; exit 2; }
done

WORK="$(mktemp -d "$ROOT/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { # emit NAME VALUE
  local name="$1" value="$2"
  case "$value" in
    ''|*[!0-9-]*) echo "ERROR: ${name} not an integer: '${value}'" >&2; exit 2 ;;
  esac
  verify_lib_emit "${name}=${value}" || exit 2
}

count_home_hits() { # count_home_hits <file> — occurrences of the /home/ prefix
  local n
  n="$(grep -o '/home/' "$1" 2>/dev/null | wc -l | tr -d ' ')"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  printf '%s\n' "$n"
}

count_blob_home_hits() { # count_blob_home_hits <git ref> <file> — HEAD-blob face
  local n
  n="$(git show "$1:$2" 2>/dev/null | grep -o '/home/' | wc -l | tr -d ' ')"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  printf '%s\n' "$n"
}

# Attribution: the artifact belongs to the fix commit, not to the later
# evidence commit. Provenance is computed once, before any artifact is written,
# so the dirty flag reflects the state the evidence describes.
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
  export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
PROV="$(verify_lib_provenance "$ISSUE")" || {
  echo "ERROR: provenance unavailable (FIX_REF=${FIX_REF:-HEAD})" >&2
  exit 2
}

BASE="${BASE_REF:-$(git merge-base origin/develop HEAD 2>/dev/null || true)}"
if [ -z "$BASE" ] || ! git rev-parse --verify "${BASE}^{commit}" >/dev/null 2>&1; then
  echo "ERROR: cannot resolve BASE (set BASE_REF)" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# row bodies
# ---------------------------------------------------------------------------

body_r1() { # > row body
  local scan_files=0 home_hits=0 blob_hits=0 repo_refs sql_exists go_exists
  local base_home base_refs mutant_hits mutant_flag
  local f

  for f in "$SHELL_FILE" "$PY_FILE"; do
    scan_files=$((scan_files + 1))
    home_hits=$((home_hits + $(count_home_hits "$f")))
    blob_hits=$((blob_hits + $(count_blob_home_hits HEAD "$f")))
  done

  repo_refs="$(grep -cE '^[[:space:]]*echo .*\$REPO_ROOT/backend/scripts/init_test_data\.(sql|go)' "$SHELL_FILE" 2>/dev/null || true)"
  case "$repo_refs" in ''|*[!0-9]*) repo_refs=0 ;; esac

  [ -f "$SQL_FILE" ] && sql_exists=1 || sql_exists=0
  [ -f "$GO_FILE" ] && go_exists=1 || go_exists=0

  # red/green: the same detectors over the pre-fix blob must still be red.
  base_home=$(( $(count_blob_home_hits "$BASE" "$SHELL_FILE") + $(count_blob_home_hits "$BASE" "$PY_FILE") ))
  base_refs="$(git show "$BASE:$SHELL_FILE" 2>/dev/null \
    | grep -cE '^[[:space:]]*echo .*\$REPO_ROOT/backend/scripts/init_test_data\.(sql|go)' || true)"
  case "$base_refs" in ''|*[!0-9]*) base_refs=0 ;; esac

  # negative proof: a mutant that puts the literal back must be flagged.
  cp "$SHELL_FILE" "$WORK/mutant.sh"
  printf '%s\n' 'echo "   - /home/probe/backend/scripts/init_test_data.sql"' >> "$WORK/mutant.sh"
  mutant_hits="$(count_home_hits "$WORK/mutant.sh")"
  [ "$mutant_hits" -gt 0 ] && mutant_flag=1 || mutant_flag=0

  echo "\$ scan files: $SHELL_FILE $PY_FILE"
  echo "\$ grep -o '/home/' (worktree) -> $home_hits"
  echo "\$ git show HEAD:<file> | grep -o '/home/' -> $blob_hits"
  echo "\$ grep -cE '^[[:space:]]*echo .*\\\$REPO_ROOT/backend/scripts/init_test_data\\.(sql|go)' $SHELL_FILE -> $repo_refs"
  echo "\$ BASE=$BASE (BASE_REF=${BASE_REF:-<merge-base origin/develop HEAD>})"
  echo "BASE_HOME_LITERAL_HITS=$base_home"
  echo "BASE_REPO_ROOT_PATH_REFS=$base_refs"
  echo "MUTANT_HOME_HITS=$mutant_hits"

  emit SCAN_FILES "$scan_files"
  emit HOME_LITERAL_HITS "$home_hits"
  emit HEAD_BLOB_HITS "$blob_hits"
  emit REPO_ROOT_PATH_REFS "$repo_refs"
  emit SQL_FILE_EXISTS "$sql_exists"
  emit GO_FILE_EXISTS "$go_exists"
  emit BASE_HOME_LITERAL_HITS "$base_home"
  emit BASE_REPO_ROOT_PATH_REFS "$base_refs"
  emit MUTANT_FLAGGED "$mutant_flag"
}

body_r2() { # > row body
  local help_out="$WORK/r2-help.out" help_exit sql_in go_in hardcoded no_side
  local base_branch unknown_exit

  bash "$SHELL_FILE" --help > "$help_out" 2>&1
  help_exit=$?

  sql_in=0
  go_in=0
  # Resolve the printed file hints (leading whitespace stripped) and require
  # both an in-repo absolute path and a real file.
  if sed 's/^[[:space:]]*//' "$help_out" | grep -qxF "$ROOT/$SQL_FILE" && [ -f "$SQL_FILE" ]; then
    sql_in=1
  fi
  if sed 's/^[[:space:]]*//' "$help_out" | grep -qxF "$ROOT/$GO_FILE" && [ -f "$GO_FILE" ]; then
    go_in=1
  fi
  hardcoded="$(count_home_hits "$help_out")"

  no_side=1
  grep -q 'Step 1: Creating service site' "$help_out" && no_side=0
  grep -q 'Setting up test data for maintenance workflow' "$help_out" && no_side=0

  # red/green: the pre-fix blob has no --help branch at all.
  base_branch="$(git show "$BASE:$SHELL_FILE" 2>/dev/null | grep -c -- '--help' || true)"
  case "$base_branch" in ''|*[!0-9]*) base_branch=0 ;; esac
  [ "$base_branch" -gt 0 ] && base_branch=1 || base_branch=0

  bash "$SHELL_FILE" --definitely-not-an-argument > "$WORK/r2-unknown.out" 2>&1
  unknown_exit=$?

  echo "\$ bash $SHELL_FILE --help (exit $help_exit)"
  sed -n '1,20p' "$help_out"
  echo "\$ bash $SHELL_FILE --definitely-not-an-argument -> exit $unknown_exit"
  echo "BASE_HELP_BRANCH=$base_branch"

  emit HELP_EXIT "$help_exit"
  emit HELP_SQL_PATH_IN_REPO "$sql_in"
  emit HELP_GO_PATH_IN_REPO "$go_in"
  emit HELP_HARDCODED_HOME "$hardcoded"
  emit HELP_NO_SIDE_EFFECT "$no_side"
  emit BASE_HELP_BRANCH "$base_branch"
  emit UNKNOWN_ARG_EXIT "$unknown_exit"
}

body_r3() { # > row body
  local help_out="$WORK/r3-help.out" help_exit report in_repo suffix hardcoded
  local branch base_branch

  python3 "$PY_FILE" --help > "$help_out" 2>&1
  help_exit=$?

  report="$(sed -n 's/^Report path: //p' "$help_out" | head -n 1)"
  in_repo=0
  case "$report" in
    "$ROOT"/*) in_repo=1 ;;
  esac
  [ -f "$ROOT/$PY_FILE" ] || in_repo=0
  suffix=0
  [ "$report" = "$ROOT/scripts/auth_debug_report.md" ] && suffix=1
  hardcoded="$(count_home_hits "$help_out")"

  branch="$(grep -c -- '--help' "$PY_FILE" || true)"
  case "$branch" in ''|*[!0-9]*) branch=0 ;; esac
  [ "$branch" -gt 0 ] && branch=1 || branch=0
  base_branch="$(git show "$BASE:$PY_FILE" 2>/dev/null | grep -c -- '--help' || true)"
  case "$base_branch" in ''|*[!0-9]*) base_branch=0 ;; esac
  [ "$base_branch" -gt 0 ] && base_branch=1 || base_branch=0

  echo "\$ python3 $PY_FILE --help (exit $help_exit)"
  sed -n '1,10p' "$help_out"
  echo "PY_HELP_BRANCH=$branch"
  echo "BASE_PY_HELP_BRANCH=$base_branch"

  emit PY_HELP_EXIT "$help_exit"
  emit PY_REPORT_PATH_IN_REPO "$in_repo"
  emit PY_REPORT_PATH_SUFFIX "$suffix"
  emit PY_HELP_HARDCODED_HOME "$hardcoded"
  emit PY_HELP_BRANCH "$branch"
  emit BASE_PY_HELP_BRANCH "$base_branch"
}

body_r4() { # > row body
  local b_out="$WORK/r4-bash.out" p_out="$WORK/r4-py.out" b_exit p_exit
  local bash_in=0 py_in=0 leak report

  HOME="$PROBE_HOME" bash "$SHELL_FILE" --help > "$b_out" 2>&1
  b_exit=$?
  HOME="$PROBE_HOME" python3 "$PY_FILE" --help > "$p_out" 2>&1
  p_exit=$?

  if sed 's/^[[:space:]]*//' "$b_out" | grep -qxF "$ROOT/$SQL_FILE"; then
    bash_in=1
  fi
  report="$(sed -n 's/^Report path: //p' "$p_out" | head -n 1)"
  case "$report" in
    "$ROOT"/*) py_in=1 ;;
  esac

  leak=$(( $(count_probe_hits "$b_out") + $(count_probe_hits "$p_out") ))

  echo "\$ HOME=$PROBE_HOME bash $SHELL_FILE --help (exit $b_exit)"
  sed -n '1,20p' "$b_out"
  echo "\$ HOME=$PROBE_HOME python3 $PY_FILE --help (exit $p_exit)"
  sed -n '1,10p' "$p_out"

  emit PROBE_BASH_IN_REPO "$bash_in"
  emit PROBE_PY_IN_REPO "$py_in"
  emit PROBE_HOME_LEAK "$leak"
  emit PROBE_BASH_EXIT "$b_exit"
  emit PROBE_PY_EXIT "$p_exit"
}

count_probe_hits() { # count_probe_hits <file> — printed paths leaking the probe home
  local n
  n="$(grep -o "$PROBE_HOME" "$1" 2>/dev/null | wc -l | tr -d ' ')"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  printf '%s\n' "$n"
}

# --- R5 helpers: runner-adoption set semantics (plan D5, Rev 2) -------------
# Non-compliant set = verify-*.sh files that are NOT exempt (verify-lib.sh /
# allowlist) and do NOT carry an adoption line (`source .../verify-lib.sh`).
runner_adoption_re() {
  printf '%s\n' '^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh'
}

allowlist_has() { # allowlist_has <file> <path>
  local f="$1" p="$2"
  [ -n "$f" ] && [ -f "$f" ] || return 1
  grep -Fxq -- "$p" "$f"
}

content_is_compliant() { # content_is_compliant <file>
  grep -qE "$(runner_adoption_re)" "$1"
}

head_runner_set() { # working-tree face (same face the guard scans)
  local allow="scripts/tests/verify-runners-allowlist.txt" p
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ "$p" = "scripts/verify-lib.sh" ] && continue
    allowlist_has "$allow" "$p" && continue
    content_is_compliant "$p" && continue
    printf '%s\n' "$p"
  done < <(git ls-files 'scripts/verify-*.sh') | sort -u
}

base_runner_set() { # commit face at BASE
  local allow="$WORK/r5-base-allowlist.txt" p
  git show "$BASE:scripts/tests/verify-runners-allowlist.txt" > "$allow" 2>/dev/null || : > "$allow"
  while IFS= read -r p; do
    case "$p" in scripts/verify-*.sh) ;; *) continue ;; esac
    [ "$p" = "scripts/verify-lib.sh" ] && continue
    allowlist_has "$allow" "$p" && continue
    git show "$BASE:$p" 2>/dev/null | grep -qE "$(runner_adoption_re)" && continue
    printf '%s\n' "$p"
  done < <(git ls-tree -r --name-only "$BASE" -- scripts) | sort -u
}

guard_runner_set() { # set reported by the real repository guard
  sed -n "s/^FAIL: runners missing 'source scripts\/verify-lib\.sh': //p" "$WORK/r5-runner.out" \
    | head -n1 | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' \
    | grep -v '^$' | sort -u
}

count_not_in() { # count_not_in <lines> <other-lines>
  local n=0 p
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    printf '%s\n' "$2" | grep -Fxq -- "$p" || n=$((n + 1))
  done <<< "$1"
  printf '%s\n' "$n"
}

body_r5() { # > row body
  local bash_syntax py_compile runner_exit head_set base_set guard_set
  local guard_match new_head mutant_set new_mutant

  bash -n "$SHELL_FILE" > "$WORK/r5-bash.err" 2>&1
  bash_syntax=$?
  python3 -c 'import sys,pathlib; p=sys.argv[1]; compile(pathlib.Path(p).read_text(encoding="utf-8"), p, "exec")' \
    "$PY_FILE" > "$WORK/r5-py.err" 2>&1
  py_compile=$?

  if ! git ls-files --error-unmatch scripts/verify-3201.sh >/dev/null 2>&1; then
    echo "ERROR: scripts/verify-3201.sh is not tracked (infrastructure error)" >&2
    exit 2
  fi

  # Real repository guard: informational only (pre-existing trunk red is not
  # locked into this row's expectations); its raw output stays in $WORK.
  bash scripts/tests/test_verify_runners_use_lib.sh > "$WORK/r5-runner.out" 2>&1
  runner_exit=$?

  head_set="$(head_runner_set)"
  base_set="$(base_runner_set)"
  guard_set="$(guard_runner_set)"

  if [ "$head_set" = "$guard_set" ]; then guard_match=1; else guard_match=0; fi
  new_head="$(count_not_in "$head_set" "$base_set")"

  # Mutant: drop the adoption line from this Issue's runner; the mutant copy
  # must actually PARTICIPATE in the criterion (audit Finding 1). If the
  # criterion wrongly treats the mutant as compliant, the set is left unchanged
  # and MUTANT_NEW_RUNNERS drops to 0 (red); otherwise the non-compliant mutant
  # replaces this Issue's entry and the new-entry count is 1.
  sed -E '/^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh/d' \
    scripts/verify-3201.sh > "$WORK/mutant-verify-3201.sh"
  [ -s "$WORK/mutant-verify-3201.sh" ] || {
    echo "ERROR: mutant copy is empty (sed produced no output)" >&2
    exit 2
  }
  mutant_compliant=0
  if content_is_compliant "$WORK/mutant-verify-3201.sh"; then
    mutant_compliant=1
    mutant_set="$head_set"
  else
    mutant_set="$(printf '%s\n%s\n' "$head_set" "scripts/verify-3201.sh" | grep -v '^$' | sort -u)"
  fi
  new_mutant="$(count_not_in "$mutant_set" "$base_set")"

  echo "\$ bash -n $SHELL_FILE -> $bash_syntax"
  echo "\$ python3 -c 'compile(...)' $PY_FILE -> $py_compile"
  echo "\$ bash scripts/tests/test_verify_runners_use_lib.sh -> $runner_exit (informational)"
  echo "RUNNER_ADOPTION_EXIT=$runner_exit (info, not in contract)"
  echo "MUTANT_COMPLIANT=$mutant_compliant (info; 1 means the criterion is broken)"
  echo "BASE=$BASE"
  echo "HEAD_NONCOMPLIANT_SET=$(printf '%s' "$head_set" | tr '\n' ' ')"
  echo "BASE_NONCOMPLIANT_SET=$(printf '%s' "$base_set" | tr '\n' ' ')"
  echo "GUARD_REPORTED_SET=$(printf '%s' "$guard_set" | tr '\n' ' ')"

  emit BASH_SYNTAX_EXIT "$bash_syntax"
  emit PY_COMPILE_EXIT "$py_compile"
  emit RUNNER_ADOPTION_NEW "$new_head"
  emit GUARD_HEAD_SET_MATCH "$guard_match"
  emit MUTANT_NEW_RUNNERS "$new_mutant"
}

# ---------------------------------------------------------------------------
# generate + reconcile
# ---------------------------------------------------------------------------

write_artifact() { # write_artifact <path> <body-file>
  { printf '%s\n' "$PROV"; cat "$2"; } > "$1"
}

missing_artifact() {
  local a
  for a in "${ALL_ARTS[@]}"; do
    [ -s "$a" ] || return 0
  done
  return 1
}

REQUESTED=()
case "$MODE" in
  all) REQUESTED=(r1 r2 r3 r4 r5) ;;
  *)   REQUESTED=("$MODE") ;;
esac

# A single-row run on a tree without the sibling artifacts regenerates the full
# set: the reconcile below always covers every contract row (fail-closed), and
# every contract command therefore works standalone.
if [ "$MODE" != "all" ] && missing_artifact; then
  REQUESTED=(r1 r2 r3 r4 r5)
  echo "NOTE: sibling artifacts missing → regenerating all rows"
fi

for row in "${REQUESTED[@]}"; do
  body="$WORK/body-$row.txt"
  "body_$row" > "$body" || { echo "ERROR: row $row failed to generate" >&2; exit 2; }
  case "$row" in
    r1) write_artifact "$ART_R1" "$body" ;;
    r2) write_artifact "$ART_R2" "$body" ;;
    r3) write_artifact "$ART_R3" "$body" ;;
    r4) write_artifact "$ART_R4" "$body" ;;
    r5) write_artifact "$ART_R5" "$body" ;;
  esac
  echo "WROTE: $(case "$row" in r1) echo "$ART_R1";; r2) echo "$ART_R2";; r3) echo "$ART_R3";; r4) echo "$ART_R4";; r5) echo "$ART_R5";; esac)"
done

# Reconcile every row against the plan's Evidence Contract, then append the same
# verdict block to each artifact so that the last line is the RESULT line.
RECONCILE="$(verify_lib_finish "$ISSUE" 2>&1)"
RC=$?
printf '%s\n' "$RECONCILE"

for a in "${ALL_ARTS[@]}"; do
  [ -f "$a" ] || continue
  printf '%s\n' "$RECONCILE" >> "$a"
done

echo "RESULT: $([ "$RC" = "0" ] && echo PASS || echo FAIL) ($MODE)"
exit "$RC"
