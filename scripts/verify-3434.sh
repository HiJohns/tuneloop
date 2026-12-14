#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3434.sh — evidence runner for #3434
#   50 evidence runners pin their fix commit instead of deriving it from git
#   history; repository-level guard + ratchet allowlist + falsifiable selftest.
#
# 用法：
#   bash scripts/verify-3434.sh r1   # guard: 51 pinned / 208 allowlisted / 0 derive violations
#   bash scripts/verify-3434.sh r2   # 50 pins == own evidence provenance mode, resolvable, ancestor
#   bash scripts/verify-3434.sh r3   # drift red/green arithmetic (#3361 / #3389)
#   bash scripts/verify-3434.sh r4   # guard selftest (5 fixtures)
#   bash scripts/verify-3434.sh r5   # bash -n on 54 touched/added shell files
#   bash scripts/verify-3434.sh r6   # zero product diff
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 按 3434 计划的 Evidence Contract 对账）。
#   * 全部 6 行为静态检查，无重命令、无锁、无网络。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    echo "usage: bash scripts/verify-3434.sh r1|r2|r3|r4|r5|r6" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3434
PLAN="$REPO/docs/evidence/$ISSUE/plan.md"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

mkdir -p "$REPO/tmp"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

tok() { # tok <output> <NAME>
  printf '%s\n' "$1" | grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" | tail -1 | sed -E "s/.*$2=//"
}

PIN_ISSUES=(
  3136 3139 3149 3152 3156 3160 3162 3168 3170 3171 3176 3177 3178 3179 3180
  3183 3193 3198 3207 3214 3219 3227 3230 3234 3243 3258 3261 3270 3275 3291
  3318 3328 3343 3361 3369 3371 3377 3381 3389 3390 3391 3392 3394 3396 3399
  3405 3414 3419 3428 3476
)

# ---------------------------------------------------------------------------
# R1 — repository-level guard
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  local out rc
  out="$(bash "$REPO/scripts/check-evidence-pins.sh" 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '^VIOLATION:' || true
  printf 'guard_exit=%s\n' "$rc"
  want PINNED 51 "$(tok "$out" PINNED)"
  want ALLOWLISTED 208 "$(tok "$out" ALLOWLISTED)"
  want DERIVE_VIOLATIONS 0 "$(tok "$out" DERIVE_VIOLATIONS)"
  want ALLOWLIST_STALE 0 "$(tok "$out" ALLOWLIST_STALE)"
  want ALLOWLIST_GROWTH 0 "$(tok "$out" ALLOWLIST_GROWTH)"
  if [ "$rc" != "0" ] || ! printf '%s\n' "$out" | grep -qx 'RESULT: PASS'; then
    fail "check-evidence-pins.sh did not pass (rc=$rc)"
  fi
  local hits files
  hits="$(bash "$REPO/scripts/check-evidence-pins.sh" --list | wc -l | tr -d ' ')"
  files="$(bash "$REPO/scripts/check-evidence-pins.sh" --list | cut -d: -f1 | sort -u | wc -l | tr -d ' ')"
  printf 'guard_list_lines=%s guard_list_files=%s\n' "$hits" "$files"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — 50 explicit pins match their own evidence provenance baseline
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  local total=0 match=0 resolvable=0 ancestor=0 n f pin base
  for n in "${PIN_ISSUES[@]}"; do
    total=$((total + 1))
    f="scripts/verify-$n.sh"
    pin="$(grep -oE 'FIX_COMMIT_PIN="[0-9a-f]{40}"' "$f" 2>/dev/null | head -1 | sed -E 's/.*="([0-9a-f]{40})"/\1/')"
    base="$(grep -rhoE '^# build=[^ ]+ # commit=[0-9a-f]{40}' "docs/evidence/$n" 2>/dev/null \
      | sed 's/.*commit=//' | sort | uniq -c | sort -rn | head -1 | awk '{print $2}')"
    if [ -n "$pin" ] && [ "$pin" = "$base" ]; then
      match=$((match + 1))
    else
      fail "pin/baseline mismatch $n pin=${pin:-<none>} base=${base:-<none>}"
    fi
    if [ -n "$pin" ] && git rev-parse --verify "${pin}^{commit}" >/dev/null 2>&1; then
      resolvable=$((resolvable + 1))
    else
      fail "pin unresolved $n: ${pin:-<none>}"
    fi
    if [ -n "$pin" ] && git merge-base --is-ancestor "$pin" HEAD >/dev/null 2>&1; then
      ancestor=$((ancestor + 1))
    else
      fail "pin is not an ancestor of HEAD $n: ${pin:-<none>}"
    fi
    printf 'runner=%s pin=%s baseline=%s\n' "$n" "${pin:-<none>}" "${base:-<none>}"
  done
  want PIN_TOTAL 50 "$total"
  want BASELINE_MATCH 50 "$match"
  want PIN_RESOLVABLE 50 "$resolvable"
  want PIN_ANCESTOR 50 "$ancestor"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — drift red/green arithmetic (immutable constants only)
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  local LEGACY_3361="85b29616bc48bcb139cfea9e4131675131546368"
  local PIN_3361="750123f83d87ec7185dc1447d2ca1612a645655e"
  local LEGACY_3389="0be2a33c36e7e4dc700ceb675e65c76968608666"
  local PIN_3389="774e19453bb9a2e3f577551afb82332d030bba67"
  local pin_subject_issue=0 legacy_subject_issue=0 drift=0
  local spec num pin legacy p l
  for spec in "3361:${PIN_3361}:${LEGACY_3361}" "3389:${PIN_3389}:${LEGACY_3389}"; do
    IFS=: read -r num pin legacy <<< "$spec"
    p=0
    l=0
    if git show -s --format=%s "$pin" 2>/dev/null | grep -qE "(#|issue-)${num}"; then p=1; fi
    if git show -s --format=%s "$legacy" 2>/dev/null | grep -qE "(#|issue-)${num}"; then l=1; fi
    pin_subject_issue=$((pin_subject_issue + p))
    legacy_subject_issue=$((legacy_subject_issue + l))
    if [ "$p" = "1" ] && [ "$l" = "0" ]; then drift=$((drift + 1)); fi
    printf 'pair_%s pin_subject_own=%s legacy_subject_own=%s pin=%s legacy=%s\n' \
      "$num" "$p" "$l" "$pin" "$legacy"
  done
  local pinned_slice legacy_slice
  pinned_slice="$(git diff --name-only "${PIN_3361}^" "$PIN_3361" | wc -l | tr -d ' ')"
  legacy_slice="$(git diff --name-only "${LEGACY_3361}^" "${LEGACY_3361}" | wc -l | tr -d ' ')"
  want DRIFT_FOUND 2 "$drift"
  want PIN_SUBJECT_ISSUE 2 "$pin_subject_issue"
  want LEGACY_SUBJECT_ISSUE 0 "$legacy_subject_issue"
  want PINNED_SLICE_FILES_3361 5 "$pinned_slice"
  want LEGACY_SLICE_FILES_3361 7 "$legacy_slice"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — guard selftest (5 falsifiable fixtures)
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  local out rc
  out="$(bash "$REPO/scripts/tests/test_check_evidence_pins.sh" 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '^FAIL:' || true
  printf 'selftest_rc=%s\n' "$rc"
  want SELFTEST_EXIT 0 "$(tok "$out" SELFTEST_EXIT)"
  want FIXTURE_UNPINNED_RED 1 "$(tok "$out" FIXTURE_UNPINNED_RED)"
  want FIXTURE_MARKER_EXEMPT 1 "$(tok "$out" FIXTURE_MARKER_EXEMPT)"
  want FIXTURE_PIN_AND_DERIVE_RED 1 "$(tok "$out" FIXTURE_PIN_AND_DERIVE_RED)"
  want FIXTURE_STALE_RED 1 "$(tok "$out" FIXTURE_STALE_RED)"
  want FIXTURE_BASELINE_RED 1 "$(tok "$out" FIXTURE_BASELINE_RED)"
  if [ "$rc" != "0" ] || ! printf '%s\n' "$out" | grep -qx 'RESULT: PASS'; then
    fail "test_check_evidence_pins.sh did not pass (rc=$rc)"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# R5 — bash -n on 54 touched/added shell files
# ---------------------------------------------------------------------------
run_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  local files=() n rc total=0 bad=0 f
  for n in "${PIN_ISSUES[@]}"; do files+=("scripts/verify-$n.sh"); done
  files+=("scripts/verify-3433.sh" "scripts/check-evidence-pins.sh" "scripts/tests/test_check_evidence_pins.sh" "scripts/verify-3434.sh")
  for f in "${files[@]}"; do
    total=$((total + 1))
    bash -n "$f" 2>/dev/null
    rc=$?
    if [ "$rc" != "0" ]; then
      bad=$((bad + 1))
      fail "bash -n failed: $f"
    fi
  done
  want BASH_N_TOTAL 54 "$total"
  want BASH_N_FAIL 0 "$bad"
  return 0
}

# ---------------------------------------------------------------------------
# R6 — zero product diff (no backend / frontend-pc / frontend-mobile / docs/spec)
# ---------------------------------------------------------------------------
run_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  local n
  n="$(git diff --name-only origin/develop -- backend frontend-pc frontend-mobile docs/spec | wc -l | tr -d ' ')"
  printf 'product_diff_files=%s\n' "$n"
  want PRODUCT_DIFF_FILES 0 "$n"
  return 0
}

finish() {
  local out rc
  out="$(verify_lib_finish "$ISSUE" --plan "$PLAN" 2>&1)"
  rc=$?
  if [ "$rc" = "2" ]; then
    printf '%s\n' "$out"
    exit 2
  fi
  printf '%s\n' "$out" | sed '$d'
  if [ "$rc" = "0" ] && [ "$FAILED" = "0" ]; then
    verify_lib_result pass
    exit 0
  fi
  verify_lib_result fail
  exit 1
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
esac
finish
