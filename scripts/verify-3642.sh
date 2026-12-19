#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3642.sh — evidence runner for #3642
#   Converge verify-3567/3574/3584/3585/3631 fix commits onto immutable
#   FIX_COMMIT_PIN values and wire scripts/check-evidence-pins.sh into the
#   registered static guard so new history-derived runners are blocked.
#
# 用法：bash scripts/verify-3642.sh <r1|r2|all>
#   r1  docs/evidence/3642/R1-pins-guard.txt
#       check-evidence-pins.sh PASS + per-runner pin/wiring/self-check/bash -n
#       + derivation list only scripts/verify-3433.sh.
#   r2  docs/evidence/3642/R2-guard-selftest.txt
#       static guard wiring + check-evidence-pins self-test fixtures +
#       test_verify_runners_use_lib.sh (EVIDENCE_PINS_PASS=1) +
#       run-static-guards.sh (2 guards, 0 failed, 0 missing).
#   all equivalent to running r1 followed by r2.
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 唯一源是 docs/evidence/3642/plan.md 合同）。
#   * 只写 docs/evidence/3642/R1-pins-guard.txt 与 R2-guard-selftest.txt；
#     全部为 repo-local 静态检查，不运行 go/npm/全量套件。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|all) ;;
  *)
    sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3642
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/3642/ must not flip dirty to true.
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

export FIX_REF="${FIX_REF:-HEAD}"

[ -r "$PLAN" ] || { echo "ERROR: missing plan snapshot: $PLAN" >&2; exit 2; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# tok <text> <NAME> — last NAME=<integer> from text (empty when absent).
tok() {
  printf '%s\n' "${1:-}" \
    | grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" \
    | tail -1 | sed -E "s/.*$2=//"
}

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else '-' + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-}"
  if [ -z "$actual" ]; then
    emit "$token=-"
    fail "$token missing (expected=$expected)"
  elif [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=-"
    fail "$token expected=$expected actual=$actual"
  fi
}

# ---------------------------------------------------------------------------
# R1 — pin convergence, guard PASS, derivations only the #3433 exemption
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2

  local guard_out guard_rc guard_pass=0
  guard_out="$(bash "$REPO/scripts/check-evidence-pins.sh" 2>&1)"
  guard_rc=$?
  if printf '%s\n' "$guard_out" | grep -q '^RESULT: PASS$'; then
    guard_pass=1
  fi
  printf '%s\n' "$guard_out" | grep -v '^RESULT:' || true

  want GUARD_EXIT 0 "$guard_rc"
  want GUARD_RESULT_PASS 1 "$guard_pass"
  want GUARD_DERIVE_VIOLATIONS 0 "$(tok "$guard_out" DERIVE_VIOLATIONS)"
  want GUARD_ALLOWLISTED 0 "$(tok "$guard_out" ALLOWLISTED)"
  want GUARD_ALLOWLIST_BASELINE 0 "$(tok "$guard_out" ALLOWLIST_BASELINE)"
  want GUARD_ALLOWLIST_STALE 0 "$(tok "$guard_out" ALLOWLIST_STALE)"
  want GUARD_ALLOWLIST_GROWTH 0 "$(tok "$guard_out" ALLOWLIST_GROWTH)"
  want GUARD_BASELINE_MISMATCH 0 "$(tok "$guard_out" BASELINE_MISMATCH)"
  want GUARD_PIN_UNRESOLVED 0 "$(tok "$guard_out" PIN_UNRESOLVED)"

  local rels=(
    scripts/verify-3567.sh
    scripts/verify-3574.sh
    scripts/verify-3584.sh
    scripts/verify-3585.sh
    scripts/verify-3631.sh
  )
  local pins=(
    0327bc637865e86b5d34661a8a516d77f2e727c6
    9b8b2b0f09dcae236e074cb1fbc54c6bf523af93
    a52c9be3ad245482662a7812598663e06ed8141c
    c0e8c5fa4b4989719c55c4f93d12f3d52072f91e
    4cc1513fbdfb1ad2ee48a9a6a5f99f2125af24a3
  )
  local match_total=0 wiring_total=0 selfcheck_total=0 bash_n_pass=0
  local i rel pin
  for i in "${!rels[@]}"; do
    rel="${rels[$i]}"
    pin="${pins[$i]}"
    [ -f "$REPO/$rel" ] || continue
    if grep -qF "FIX_COMMIT_PIN=\"$pin\"" "$REPO/$rel" 2>/dev/null; then
      match_total=$((match_total + 1))
    fi
    if grep -qF 'export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"' "$REPO/$rel" 2>/dev/null; then
      wiring_total=$((wiring_total + 1))
    fi
    if grep -qF 'git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}"' "$REPO/$rel" 2>/dev/null; then
      selfcheck_total=$((selfcheck_total + 1))
    fi
    if bash -n "$REPO/$rel" >/dev/null 2>&1; then
      bash_n_pass=$((bash_n_pass + 1))
    fi
  done

  want PIN_MATCH_TOTAL 5 "$match_total"
  want PIN_REF_WIRING_TOTAL 5 "$wiring_total"
  want PIN_SELFCHECK_TOTAL 5 "$selfcheck_total"
  want BASH_N_PASS 5 "$bash_n_pass"

  local list_out files derive_files only_exempt=0
  list_out="$(bash "$REPO/scripts/check-evidence-pins.sh" --list 2>&1 || true)"
  files="$(printf '%s\n' "$list_out" | cut -d: -f1 | grep -v '^$' | sort -u || true)"
  derive_files="$(printf '%s\n' "$files" | grep -c . || true)"
  if [ "$derive_files" = "1" ] && [ "$files" = "scripts/verify-3433.sh" ]; then
    only_exempt=1
  fi
  want DERIVE_GREP_FILES 1 "$derive_files"
  want DERIVE_GREP_ONLY_EXEMPT 1 "$only_exempt"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — static guard wiring + falsifiable guard self-test + aggregate PASS
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2

  local wired=0 guard_list
  guard_list="$(bash "$REPO/scripts/run-static-guards.sh" --list 2>/dev/null || true)"
  if grep -qF 'check-evidence-pins.sh' "$REPO/scripts/tests/test_verify_runners_use_lib.sh" 2>/dev/null \
     && printf '%s\n' "$guard_list" | grep -qxF 'scripts/tests/test_verify_runners_use_lib.sh'; then
    wired=1
  fi
  want STATIC_GUARD_WIRED 1 "$wired"

  local selftest_out selftest_rc
  selftest_out="$(bash "$REPO/scripts/tests/test_check_evidence_pins.sh" 2>&1)"
  selftest_rc=$?
  printf '%s\n' "$selftest_out" | grep -E '^FAIL:' || true
  want CHECK_PINS_SELFTEST_EXIT 0 "$selftest_rc"
  want FIXTURE_UNPINNED_RED 1 "$(tok "$selftest_out" FIXTURE_UNPINNED_RED)"
  want FIXTURE_PIN_AND_DERIVE_RED 1 "$(tok "$selftest_out" FIXTURE_PIN_AND_DERIVE_RED)"
  want FIXTURE_BASELINE_RED 1 "$(tok "$selftest_out" FIXTURE_BASELINE_RED)"

  local runners_out runners_rc
  runners_out="$(bash "$REPO/scripts/tests/test_verify_runners_use_lib.sh" 2>&1)"
  runners_rc=$?
  printf '%s\n' "$runners_out" | grep -E '^FAIL:' || true
  want RUNNERS_GUARD_EXIT 0 "$runners_rc"
  want EVIDENCE_PINS_PASS 1 "$(tok "$runners_out" EVIDENCE_PINS_PASS)"
  want RUNNERS_NONCOMPLIANT 0 "$(tok "$runners_out" RUNNERS_NONCOMPLIANT)"

  local guards_out guards_rc
  guards_out="$(bash "$REPO/scripts/run-static-guards.sh" 2>&1)"
  guards_rc=$?
  printf '%s\n' "$guards_out" | grep -E '^GUARDS_' || true
  want STATIC_GUARDS_EXIT 0 "$guards_rc"
  want STATIC_GUARDS_RUN 2 "$(tok "$guards_out" GUARDS_RUN)"
  want STATIC_GUARDS_FAILED 0 "$(tok "$guards_out" GUARDS_FAILED)"
  want STATIC_GUARDS_MISSING 0 "$(tok "$guards_out" GUARDS_MISSING)"
  return 0
}

# extract_row_plan <row-id> <out> — derive a single-row plan for per-row
# reconciliation; token truth still comes verbatim from the committed plan.
extract_row_plan() {
  local row_id="$1" out="$2"
  awk -v id="$row_id" '
    /^## Evidence Contract/ { insec = 1; print; next }
    insec && /^#/ { exit }
    insec && /^[ \t]*\|/ {
      n = split($0, cells, "|")
      cell = cells[2]
      sub(/^[ \t]+/, "", cell)
      sub(/[ \t]+$/, "", cell)
      if (cell ~ /行[ \t]*ID/ || cell ~ /^[-: ]+$/) { print; next }
      if (toupper(cell) == toupper(id)) { print; exit }
    }
  ' "$PLAN" > "$out"
}

run_row() {
  local row="$1" out body row_plan
  case "$row" in
    r1) out="$OUT_DIR/R1-pins-guard.txt" ;;
    r2) out="$OUT_DIR/R2-guard-selftest.txt" ;;
    *) return 2 ;;
  esac
  FAILED=0
  body="$WORK/body-$row.txt"
  row_plan="$WORK/plan-$row.md"
  run_$row > "$body" 2>&1
  local body_rc=$?
  if [ "$body_rc" = "2" ]; then
    echo "INFRA_FAILED=$row rc=2 (artifact not written)" >&2
    return 2
  fi
  cat "$body" > "$out"
  extract_row_plan "$row" "$row_plan"

  if [ "$FAILED" != "0" ]; then
    verify_lib_finish "$ISSUE" --plan "$row_plan" > "$WORK/finish-$row.txt" 2>&1 || true
    grep -v '^RESULT: ' "$WORK/finish-$row.txt" >> "$out" || true
    verify_lib_result fail >> "$out"
    echo "ARTIFACT:$out" >&2
    tail -n 1 "$out" >&2
    return 1
  fi

  verify_lib_finish "$ISSUE" --plan "$row_plan" >> "$out"
  local vrc=$?
  echo "ARTIFACT:$out" >&2
  head -n 2 "$out" >&2
  tail -n 1 "$out" >&2
  return "$vrc"
}

ROWS=()
case "$MODE" in
  all) ROWS=(r1 r2) ;;
  *) ROWS=("$MODE") ;;
esac

OVERALL=0
for row in "${ROWS[@]}"; do
  if ! run_row "$row"; then
    OVERALL=1
  fi
done
exit "$OVERALL"
