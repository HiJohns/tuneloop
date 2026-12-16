#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3093.sh — evidence runner for #3093
#   pin `verify-2827.sh` r5/r4 recount input to the #2827 fix commit snapshot
#
# 用法：bash scripts/verify-3093.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3093/R1-pinned-clean.txt
#       clean tree: `verify-2827.sh r5` (EVIDENCE_DIR redirected) is green with the
#       pinned input; pin identity self-proof; pinned-tree scan rows == the baseline
#       committed at the pin (scanner-semantics drift guard)
#       → PIN_R5_EXIT / FROZEN_PIN_MATCH / FROZEN_RECALC_UNIQUE / FROZEN_RECALC_OCC
#         / FROZEN_RECALC_MATCH / SCOPE_DOC_FROZEN / PINNED_BASELINE_ROWS_MATCH
#   r2  docs/evidence/3093/R2-decoupling-negative.txt
#       decoupling negative: probe one ASCII `"message"` literal in a frozen file to
#       Chinese → live-tree totals change, the pre-fix script replay goes red, the
#       fixed r5 under the same probed tree stays 246/345, the probe is restored, and
#       a bad pin fails closed (no silent fallback to the working tree)
#       → PROBE_APPLIED / LIVE_TOTAL_CHANGED / PREFIX_REPLAY_EXIT / PREFIX_REPLAY_RED
#         / PREFIX_UNIQUE_NE_246 / PINNED_UNDER_PROBE_EXIT / PINNED_UNCHANGED
#         / PROBE_RESTORED / TREE_CLEAN_AFTER / BAD_PIN_EXIT / BAD_PIN_FAILCLOSED
#         / BAD_PIN_FALLBACK
#   r3  docs/evidence/3093/R3-baseline-pin.txt
#       r4 baseline pinned: `verify-2827.sh r4` green with $new taken from the pin
#       → R4_EXIT / EXEMPT_ROWS_PRESENT / BASELINE_ADDED_ROWS / BASELINE_PINNED
#         / BASELINE_REMOVED_MIN_OK
#   r4  docs/evidence/3093/R4-inputs-untouched.txt
#       acceptance inputs untouched by this Issue (scope doc / both baselines / scanner
#       / runner allowlist), the 10 pre-existing assertions still present, the new
#       runner sources verify-lib, the doc pin prefix intact
#       → SCOPE_DOC_TOUCHED / BASELINE_TOUCHED / SCANNER_TOUCHED / ALLOWLIST_TOUCHED
#         / PIN_ASSERT_LINES / NEW_RUNNER_SOURCES_LIB / DOC_PIN_PREFIX
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 仓库根无 go.mod / package.json：无 go/npm 命令，全部是仓内脚本 + 扫描器。
#   * 产物生成顺序（重要）：verify_lib_finish 对账**全部**合同行，因此 4 份产物齐备
#     前先跑的那一行会得 RESULT: FAIL（预期）。全 4 份落盘后再各跑一遍即全绿。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="158b2f2ce227c400eeaba26e5d501dff67ffe37d"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="3ff98fbe87b03e1ef1c0eaa71ecaf49fe6ae9e6f"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3093
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

VERIFY_2827="scripts/verify-2827.sh"
SCANNER="scripts/scan-ascii-messages.sh"
BASELINE="docs/ops/ascii-message-baseline.txt"
EXPR_BASELINE="docs/ops/ascii-message-expr-baseline.txt"
SCOPE_DOC="docs/ops/ascii-message-scope.md"
ALLOWLIST="scripts/tests/verify-runners-allowlist.txt"
PIN_PREFIX="427b66f09"
PIN_COMMIT="${FROZEN_PIN_COMMIT:-427b66f09a6aeaed133529399da45719924f6ad0}"
BAD_PIN="$(printf '0%.0s' $(seq 1 40))"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
printf 'FROZEN_PIN=%s\n' "$PIN_COMMIT"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
PROBE_BACKUP=""
PREFIX_SCRIPT="scripts/.prefix-2827-3093.sh"
cleanup() {
  [ -n "$PROBE_BACKUP" ] && [ -f "$PROBE_BACKUP" ] && cp "$PROBE_BACKUP" backend/handlers/site.go 2>/dev/null
  rm -f "$PREFIX_SCRIPT"
  rm -rf "$WORK"
}
trap cleanup EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# token_of <file> <NAME> <fallback> — last `NAME=<int>` value in an artifact.
token_of() {
  local value
  value="$(sed -n "s/^$2=\\(-\{0,1\}[0-9][0-9]*\\)$/\\1/p" "$1" 2>/dev/null | tail -n 1)"
  printf '%s\n' "${value:-$3}"
}

# frozen_files — single source of truth: the FROZEN_FILES block in verify-2827.sh.
frozen_files() {
  sed -n '/^FROZEN_FILES=(/,/^)/p' "$VERIFY_2827" | sed -e '1d' -e '$d' | tr -s '[:space:]' ' '
}
read -r -a FROZEN <<< "$(frozen_files)"
FROZEN_COUNT="${#FROZEN[@]}"

# scan_tree <root> <out> — authoritative scanner, repo baselines untouched.
scan_tree() {
  ASCII_SCAN_ROOT="$1" ASCII_BASELINE="$2.raw" bash "$SCANNER" --update-baseline > /dev/null 2>&1 || return 1
  grep -v '^#' "$2.raw" > "$2" || return 1
}

# frozen_totals <rows> — "unique occ" over the 15 frozen files (same set as r5).
frozen_totals() {
  local list
  list="$(printf '%s\n' "${FROZEN[@]}")"
  awk -F'\t' -v list="$list" '
    BEGIN { n=split(list, a, "\n"); for (i=1;i<=n;i++) if (a[i] != "") want["backend/handlers/" a[i]] = 1 }
    ($1 in want) { u += 1; o += $3 }
    END { printf "%d %d\n", u+0, o+0 }' "$1"
}

# changed_count <base> <paths...> — number of paths changed between <base> and HEAD.
changed_count() {
  local base="$1"; shift
  git diff --name-only "$base" HEAD -- "$@" 2>/dev/null | grep -c . || true
}

# ---------------------------------------------------------------------------
# r1 — clean tree: pinned r5 green + pin identity + scanner-drift cross-check
# ---------------------------------------------------------------------------
run_r1() {
  local clean="$OUT_DIR/clean"
  local art="$OUT_DIR/clean/R5-scope-doc.txt"
  local pin_tree="$WORK/pin-tree" r5_exit=0 rows_ok=0 pin_rows=0 base_rows=0

  rm -rf "$clean"; mkdir -p "$clean"
  if EVIDENCE_DIR="$clean" bash "$VERIFY_2827" r5 > "$WORK/r5.log" 2>&1; then
    r5_exit=0
  else
    r5_exit=$?
  fi

  emit PIN_R5_EXIT "$r5_exit"
  emit FROZEN_PIN_MATCH "$(token_of "$art" FROZEN_PIN_MATCH 0)"
  emit FROZEN_RECALC_UNIQUE "$(token_of "$art" FROZEN_RECALC_UNIQUE 0)"
  emit FROZEN_RECALC_OCC "$(token_of "$art" FROZEN_RECALC_OCC 0)"
  emit FROZEN_RECALC_MATCH "$(token_of "$art" FROZEN_RECALC_MATCH 0)"
  emit SCOPE_DOC_FROZEN "$(token_of "$art" SCOPE_DOC_FROZEN 0)"

  # Cross-check: the pinned tree scanned with today's scanner must reproduce exactly
  # the baseline committed at the pin — scanner-semantics drift shows up here.
  mkdir -p "$pin_tree"
  if git archive "$PIN_COMMIT" backend/handlers backend/middleware 2>/dev/null | tar -x -C "$pin_tree" \
    && scan_tree "$pin_tree" "$WORK/pin-rows.txt"; then
    pin_rows="$(grep -c . "$WORK/pin-rows.txt" || true)"
    base_rows="$(git show "$PIN_COMMIT:$BASELINE" 2>/dev/null | grep -vc '^#' || true)"
    [ "${pin_rows:-0}" = "${base_rows:-0}" ] && rows_ok=1
  else
    echo "FAIL: cannot cross-check the pin tree (git archive/scan)" >&2
  fi
  printf 'PIN_TREE_SCAN_ROWS=%s\n' "${pin_rows:-0}"
  printf 'PIN_BASELINE_ROWS=%s\n' "${base_rows:-0}"
  printf 'FROZEN_FILES_COUNT=%s\n' "$FROZEN_COUNT"
  emit PINNED_BASELINE_ROWS_MATCH "$rows_ok"

  echo "--- verify-2827.sh r5 (pinned input) exit=$r5_exit"
  sed -n '1,6p' "$WORK/r5.log"
}

# ---------------------------------------------------------------------------
# r2 — decoupling negative: probe / pre-fix replay red / fixed stays green /
#      restore / bad pin fails closed
# ---------------------------------------------------------------------------
run_r2() {
  local probe_file="backend/handlers/site.go"
  local neg="$OUT_DIR/negative" pre="$OUT_DIR/prefix-red" bad="$OUT_DIR/failclosed"
  local before="$WORK/live-before.txt" after="$WORK/live-after.txt"
  local b_u=0 b_o=0 a_u=0 a_o=0
  local probe_applied=0 live_changed=0 prefix_exit=1 prefix_red=0 prefix_ne_246=0
  local pinned_exit=1 pinned_unchanged=0 restored=0 clean_after=0
  local bad_exit=1 bad_failclosed=0 bad_fallback=0
  local precondition_ok=1 first_fix prefix_art bad_art pu po

  [ -z "$(git status --porcelain -- "$probe_file")" ] || {
    precondition_ok=0
    echo "PRECONDITION_FAIL: $probe_file has local changes (probe needs a clean file)" >&2
  }

  if [ "$precondition_ok" -eq 1 ]; then
    # 1. live tree totals before the probe
    if scan_tree "" "$before"; then
      read -r b_u b_o <<< "$(frozen_totals "$before")"
    else
      echo "FAIL: live scan (before probe) failed" >&2
    fi

    # 2. apply the probe: first pure-ASCII `"message"` literal → Chinese (Go-valid)
    PROBE_BACKUP="$WORK/site.go.bak"
    cp "$probe_file" "$PROBE_BACKUP" || echo "FAIL: cannot back up $probe_file" >&2
    if python3 - "$probe_file" > "$WORK/probe.log" 2>&1 <<'PROBE_PY'
import re
import sys

path = sys.argv[1]
src = open(path, encoding='utf-8').read()
pat = re.compile(r'("message":\s*)"[A-Za-z][^"]*"')
m = pat.search(src)
if not m:
    print("PROBE_TARGET=none")
    sys.exit(1)
line = src.count("\n", 0, m.start()) + 1
src = src[:m.start()] + m.group(1) + '"\u63a2\u9488\u5360\u4f4d"' + src[m.end():]
open(path, "w", encoding='utf-8').write(src)
print("PROBE_TARGET_LINE=%d" % line)
print("PROBE_OLD_LITERAL=%s" % m.group(0))
PROBE_PY
    then
      cat "$WORK/probe.log"
    else
      cat "$WORK/probe.log" 2>/dev/null || true
      echo "FAIL: probe could not rewrite a pure-ASCII message literal" >&2
    fi
    if [ -z "$(git status --porcelain --untracked-files=no -- "$probe_file")" ]; then
      probe_applied=0
      echo "PROBE_APPLIED=0 (git diff shows no change)"
    else
      probe_applied=1
      echo "PROBE_APPLIED=1"
      printf 'PROBE_DIFF=%s\n' "$(git diff --numstat -- "$probe_file" | tr '\t' ':')"
    fi

    # 3. live tree totals after the probe must differ (probe is not a no-op)
    if scan_tree "" "$after"; then
      read -r a_u a_o <<< "$(frozen_totals "$after")"
    else
      echo "FAIL: live scan (after probe) failed" >&2
    fi
    printf 'LIVE_TOTAL_BEFORE=%s/%s\n' "$b_u" "$b_o"
    printf 'LIVE_TOTAL_AFTER=%s/%s\n' "$a_u" "$a_o"
    [ "$b_u/$b_o" != "$a_u/$a_o" ] && live_changed=1

    # 4. pre-fix script replay on the probed tree: assertions/inputs untouched, only
    #    the evidence directory redirected (so #2827 artifacts are never overwritten).
    first_fix="${first_fix:-$FIX_FIRST_PIN}"
    rm -rf "$pre"; mkdir -p "$pre"
    if [ -n "$first_fix" ] && git show "${first_fix}^:scripts/verify-2827.sh" > "$PREFIX_SCRIPT" 2>/dev/null; then
      sed -i 's#^EDIR="docs/evidence/\$ISSUE"$#EDIR="docs/evidence/3093/prefix-red"#' "$PREFIX_SCRIPT"
      if grep -qF 'EDIR="docs/evidence/3093/prefix-red"' "$PREFIX_SCRIPT"; then
        if bash "$PREFIX_SCRIPT" r5 > "$WORK/prefix.log" 2>&1; then
          prefix_exit=0
        else
          prefix_exit=$?
        fi
        prefix_art="$pre/R5-scope-doc.txt"
        if [ -f "$prefix_art" ]; then
          grep -q '^RESULT: FAIL$' "$prefix_art" && prefix_red=1
          pu="$(token_of "$prefix_art" FROZEN_RECALC_UNIQUE 246)"
          printf 'PREFIX_RECALC_UNIQUE=%s\n' "$pu"
          [ "$pu" != "246" ] && prefix_ne_246=1
        else
          echo "FAIL: pre-fix replay produced no artifact" >&2
        fi
        grep -q 'RESULT: FAIL' "$WORK/prefix.log" || true
      else
        echo "FAIL: could not redirect the pre-fix script evidence dir (refusing to run it)" >&2
      fi
      rm -f "$PREFIX_SCRIPT"
    else
      echo "FAIL: cannot read the pre-fix verify-2827.sh (first fix commit=${first_fix:-none})" >&2
    fi

    # 5. fixed r5 under the SAME probed tree must stay at the pinned numbers
    rm -rf "$neg"; mkdir -p "$neg"
    if EVIDENCE_DIR="$neg" bash "$VERIFY_2827" r5 > "$WORK/pinned.log" 2>&1; then
      pinned_exit=0
    else
      pinned_exit=$?
    fi
    pu="$(token_of "$neg/R5-scope-doc.txt" FROZEN_RECALC_UNIQUE none)"
    po="$(token_of "$neg/R5-scope-doc.txt" FROZEN_RECALC_OCC none)"
    printf 'PINNED_UNDER_PROBE_TOTALS=%s/%s\n' "$pu" "$po"
    [ "$pu/$po" = "246/345" ] && pinned_unchanged=1

    # 6. restore the probe file
    if cp "$PROBE_BACKUP" "$probe_file" 2>/dev/null; then
      if [ -z "$(git status --porcelain --untracked-files=no -- "$probe_file")" ]; then
        restored=1
      fi
    fi
    PROBE_BACKUP=""
    [ -z "$(git status --porcelain --untracked-files=no -- . ':(exclude)docs/evidence' ':(exclude)tmp' 2>/dev/null)" ] \
      && clean_after=1

    # 7. bad pin must fail closed: no fallback to the working tree scan
    rm -rf "$bad"; mkdir -p "$bad"
    if FROZEN_PIN_COMMIT="$BAD_PIN" EVIDENCE_DIR="$bad" bash "$VERIFY_2827" r5 > "$WORK/badpin.log" 2>&1; then
      bad_exit=0
    else
      bad_exit=$?
    fi
    bad_art="$bad/R5-scope-doc.txt"
    if [ -f "$bad_art" ] && grep -q '^FAIL:' "$bad_art" && ! grep -q '^RESULT: PASS$' "$bad_art"; then
      bad_failclosed=1
    fi
    if [ -f "$bad_art" ] && grep -q '^FROZEN_RECALC_UNIQUE=' "$bad_art"; then
      bad_fallback=1
    fi
    printf 'BAD_PIN_LOG_TAIL=%s\n' "$(tail -n 2 "$WORK/badpin.log" 2>/dev/null | tr '\n' ' ')"
  fi

  emit PROBE_APPLIED "$probe_applied"
  emit LIVE_TOTAL_CHANGED "$live_changed"
  emit PREFIX_REPLAY_EXIT "$prefix_exit"
  emit PREFIX_REPLAY_RED "$prefix_red"
  emit PREFIX_UNIQUE_NE_246 "$prefix_ne_246"
  emit PINNED_UNDER_PROBE_EXIT "$pinned_exit"
  emit PINNED_UNCHANGED "$pinned_unchanged"
  emit PROBE_RESTORED "$restored"
  emit TREE_CLEAN_AFTER "$clean_after"
  emit BAD_PIN_EXIT "$bad_exit"
  emit BAD_PIN_FAILCLOSED "$bad_failclosed"
  emit BAD_PIN_FALLBACK "$bad_fallback"
}

# ---------------------------------------------------------------------------
# r3 — r4 baseline pinned
# ---------------------------------------------------------------------------
run_r3() {
  local bp="$OUT_DIR/baseline-pin"
  local art="$OUT_DIR/baseline-pin/R4-baseline.txt"
  local r4_exit=1 removed=0 min_ok=0

  rm -rf "$bp"; mkdir -p "$bp"
  if EVIDENCE_DIR="$bp" bash "$VERIFY_2827" r4 > "$WORK/r4.log" 2>&1; then
    r4_exit=0
  else
    r4_exit=$?
  fi

  removed="$(token_of "$art" BASELINE_REMOVED_ROWS 0)"
  [ "${removed:-0}" -ge 122 ] && min_ok=1
  printf 'BASELINE_REMOVED_ROWS_SEEN=%s\n' "$removed"
  emit R4_EXIT "$r4_exit"
  emit EXEMPT_ROWS_PRESENT "$(token_of "$art" EXEMPT_ROWS_PRESENT 0)"
  emit BASELINE_ADDED_ROWS "$(token_of "$art" BASELINE_ADDED_ROWS 1)"
  emit BASELINE_PINNED "$(token_of "$art" BASELINE_PINNED 0)"
  emit BASELINE_REMOVED_MIN_OK "$min_ok"
}

# ---------------------------------------------------------------------------
# r4 — acceptance inputs untouched + assertion strength + runner compliance
# ---------------------------------------------------------------------------
run_r4() {
  local base scope_n baseline_n scanner_n allowlist_n
  local scope_t=0 baseline_t=0 scanner_t=0 allowlist_t=0
  local pin_assert=0 lib_ok=0 doc_pin=0

  base="$(git merge-base origin/develop HEAD 2>/dev/null || true)"
  [ -n "$base" ] || base="$(git rev-parse "${FIX_REF:-HEAD}^" 2>/dev/null || git rev-parse HEAD)"
  printf 'BASE=%s\n' "$base"

  scope_n="$(changed_count "$base" "$SCOPE_DOC")"
  baseline_n="$(changed_count "$base" "$BASELINE" "$EXPR_BASELINE")"
  scanner_n="$(changed_count "$base" "$SCANNER")"
  allowlist_n="$(changed_count "$base" "$ALLOWLIST")"
  [ "${scope_n:-0}" -gt 0 ] && scope_t=1
  [ "${baseline_n:-0}" -gt 0 ] && baseline_t=1
  [ "${scanner_n:-0}" -gt 0 ] && scanner_t=1
  [ "${allowlist_n:-0}" -gt 0 ] && allowlist_t=1
  printf 'CHANGED_COUNTS scope=%s baseline=%s scanner=%s allowlist=%s\n' \
    "${scope_n:-0}" "${baseline_n:-0}" "${scanner_n:-0}" "${allowlist_n:-0}"

  # The 10 assertions r5/r4 must keep (no assertion weakening).
  local -a kept=(
    'token_is "$artifact" SCOPE_DOC_P2_ALL 1'
    'token_is "$artifact" SCOPE_DOC_FROZEN 1'
    'token_is "$artifact" SCOPE_DOC_ZERO_HITS 1'
    'token_is "$artifact" FROZEN_RECALC_MATCH 1'
    'token_is "$artifact" FROZEN_RECALC_UNIQUE 246'
    'token_is "$artifact" FROZEN_RECALC_OCC 345'
    'token_is "$artifact" FROZEN_PIN_MATCH 1'
    'token_is "$artifact" BASELINE_ADDED_ROWS 0'
    'token_is "$artifact" EXEMPT_ROWS_PRESENT 9'
    '-ge 122'
  )
  local needle
  for needle in "${kept[@]}"; do
    if grep -qF -- "$needle" "$VERIFY_2827"; then
      pin_assert=$((pin_assert + 1))
    else
      printf 'PIN_ASSERT_MISSING=%s\n' "$needle"
    fi
  done

  grep -Eq '(^|[[:space:]])(source|\.)[[:space:]]+[^[:space:]]*verify-lib\.sh' scripts/verify-3093.sh \
    && lib_ok=1
  grep -qF "$PIN_PREFIX" "$SCOPE_DOC" && doc_pin=1

  emit SCOPE_DOC_TOUCHED "$scope_t"
  emit BASELINE_TOUCHED "$baseline_t"
  emit SCANNER_TOUCHED "$scanner_t"
  emit ALLOWLIST_TOUCHED "$allowlist_t"
  emit PIN_ASSERT_LINES "$pin_assert"
  emit NEW_RUNNER_SOURCES_LIB "$lib_ok"
  emit DOC_PIN_PREFIX "$doc_pin"
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
esac

verify_lib_finish "$ISSUE"
exit $?
