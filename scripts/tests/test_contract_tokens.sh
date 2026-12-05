#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_contract_tokens.sh — fixture matrix for
# scripts/contract-tokens.sh (#3046).
#
# Covers Issue acceptance matrix rows 1–7:
#   1 tokens complete + values equal      -> --verify exit 0, MISS=0
#   2 one token missing                   -> exit 1, MISS:<row>:<token>
#   3 value differs from the contract     -> exit 1, VALUE_MISMATCH:...
#   4 contract renamed, artifact still on the old name
#                                         -> exit 1 (+ --diff lists the rename)
#   5 `assert_type: prose` row            -> skipped, listed as MANUAL_ROW
#   6 one row with several artifacts      -> --lint-plan BAD_ARTIFACT
#   7 aggregate + per-platform in one row -> --lint-plan INCONSISTENT_GRANULARITY
#
# `--doc-check` validates the AGENTS.md section R4 depends on.
#
# Negative cases must fail the tool; a tool that lets them through fails here.
#
# Usage: bash scripts/tests/test_contract_tokens.sh [--doc-check]
# Exit: 0 all assertions pass, 1 assertion failed.
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT" || exit 2

# shellcheck source=../verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

CT="$ROOT/scripts/contract-tokens.sh"
FIX="scripts/tests/fixtures/contract-tokens"
DOC="AGENTS.md"
FAIL=0

fail() { echo "FAIL: $*" >&2; FAIL=1; }

run_tool() { # <args...> -> OUT, RC
  OUT="$(bash "$CT" "$@" 2>&1)"
  RC=$?
}

expect_rc() { # <want> <label>
  if [ "$RC" != "$1" ]; then
    fail "$2: expected exit $1, got $RC"
    printf '%s\n' "$OUT" >&2
  fi
}

expect_out() { # <fixed-string> <label>
  if ! printf '%s\n' "$OUT" | grep -qF -- "$1"; then
    fail "$2: missing output '$1'"
    printf '%s\n' "$OUT" >&2
  fi
}

verify_lib_provenance 3046

doc_check() {
  local section tokens_ok=1 runner_lib=1 singlesource=1 checklist=1 allowlist=1
  section="$(awk '
    /^## .*证据 runner 与合同 token/ { ins = 1; next }
    ins && /^## / { exit }
    ins { print }
  ' "$DOC")"
  [ -n "$section" ] || runner_lib=0
  # DOC_RUNNER_LIB: new/modified runners must source the shared lib and finish with it
  if ! printf '%s' "$section" | grep -qF 'scripts/verify-lib.sh'; then runner_lib=0; fi
  if ! printf '%s' "$section" | grep -qF 'verify_lib_finish'; then runner_lib=0; fi
  # DOC_TOKEN_SINGLESOURCE: the plan contract is the only token source
  if ! printf '%s' "$section" | grep -qF '唯一源'; then singlesource=0; fi
  if ! printf '%s' "$section" | grep -qF 'Evidence Contract'; then singlesource=0; fi
  # DOC_CHECKLIST_USAGE: implementation starts from --checklist
  if ! printf '%s' "$section" | grep -qF -- '--checklist'; then checklist=0; fi
  # DOC_ALLOWLIST_SHRINK: allowlist may only shrink
  if ! printf '%s' "$section" | grep -qF 'verify-runners-allowlist.txt'; then allowlist=0; fi
  if ! printf '%s' "$section" | grep -qF '只减不增'; then allowlist=0; fi

  [ "$runner_lib" = "1" ] || fail "doc: missing runner/lib rule"
  [ "$singlesource" = "1" ] || fail "doc: missing single-source rule"
  [ "$checklist" = "1" ] || fail "doc: missing --checklist usage"
  [ "$allowlist" = "1" ] || fail "doc: missing allowlist shrink rule"

  echo "DOC_RUNNER_LIB=$runner_lib"
  echo "DOC_TOKEN_SINGLESOURCE=$singlesource"
  echo "DOC_CHECKLIST_USAGE=$checklist"
  echo "DOC_ALLOWLIST_SHRINK=$allowlist"
  tokens_ok=1
  : "$tokens_ok"
}

if [ "${1:-}" = "--doc-check" ]; then
  doc_check
else
  # --- 1. tokens complete and values equal --------------------------------
  run_tool --plan "$FIX/plan-ok.md" --verify
  expect_rc 0 "ok/verify"
  expect_out "VERIFY_MISS=0" "ok/verify"
  expect_out "VERIFY_HIT=2" "ok/verify"
  if [ "$RC" = "0" ] && printf '%s\n' "$OUT" | grep -q 'VERIFY_MISS=0' \
     && printf '%s\n' "$OUT" | grep -q 'VERIFY_HIT=2'; then
    echo "FIXTURE_OK=1"
  else
    echo "FIXTURE_OK=0"
  fi

  # --- 2. missing token ---------------------------------------------------
  run_tool --plan "$FIX/plan-miss.md" --verify
  expect_rc 1 "miss/verify"
  expect_out "MISS:R1:FIXTURE_BETA" "miss/verify"
  if [ "$RC" = "1" ] && printf '%s\n' "$OUT" | grep -qF 'MISS:R1:FIXTURE_BETA'; then
    echo "FIXTURE_MISS=1"
  else
    echo "FIXTURE_MISS=0"
  fi

  # --- 3. value differs from the contract --------------------------------
  run_tool --plan "$FIX/plan-value-mismatch.md" --verify
  expect_rc 1 "value-mismatch/verify"
  expect_out "VALUE_MISMATCH:R1:FIXTURE_BETA expected=2 actual=9" "value-mismatch/verify"
  if [ "$RC" = "1" ] && printf '%s\n' "$OUT" | grep -qF 'VALUE_MISMATCH:R1:FIXTURE_BETA expected=2 actual=9'; then
    echo "FIXTURE_VALUE_MISMATCH=1"
  else
    echo "FIXTURE_VALUE_MISMATCH=0"
  fi

  # --- 4. renamed contract token, artifact still on the old name ---------
  run_tool --plan "$FIX/plan-renamed.md" --verify
  expect_rc 1 "renamed/verify"
  expect_out "MISS:R1:FIXTURE_GAMMA" "renamed/verify"
  RENAME_VERIFY=0
  if [ "$RC" = "1" ] && printf '%s\n' "$OUT" | grep -qF 'MISS:R1:FIXTURE_GAMMA'; then
    RENAME_VERIFY=1
  fi
  run_tool --plan "$FIX/plan-renamed.md" --diff "$FIX/plan-ok.md"
  expect_rc 0 "renamed/diff"
  expect_out "TOKEN_CHANGED:R1:FIXTURE_BETA->FIXTURE_GAMMA" "renamed/diff"
  expect_out "TOKEN_REMOVED:R1:FIXTURE_BETA=2" "renamed/diff"
  expect_out "TOKEN_ADDED:R1:FIXTURE_GAMMA=2" "renamed/diff"
  RENAME_DIFF=0
  if printf '%s\n' "$OUT" | grep -qF 'TOKEN_CHANGED:R1:FIXTURE_BETA->FIXTURE_GAMMA' \
     && printf '%s\n' "$OUT" | grep -qF 'TOKEN_REMOVED:R1:FIXTURE_BETA=2' \
     && printf '%s\n' "$OUT" | grep -qF 'TOKEN_ADDED:R1:FIXTURE_GAMMA=2'; then
    RENAME_DIFF=1
  fi
  if [ "$RENAME_VERIFY" = "1" ] && [ "$RENAME_DIFF" = "1" ]; then
    echo "FIXTURE_RENAME_DIFF=1"
  else
    echo "FIXTURE_RENAME_DIFF=0"
  fi

  # --- 5. prose row is exempt but listed as manual -----------------------
  run_tool --plan "$FIX/plan-prose.md" --verify
  expect_rc 0 "prose/verify"
  expect_out "MANUAL_ROW:R1" "prose/verify"
  if [ "$RC" = "0" ] && printf '%s\n' "$OUT" | grep -qF 'MANUAL_ROW:R1' \
     && ! printf '%s\n' "$OUT" | grep -q 'MISS:'; then
    echo "FIXTURE_PROSE_SKIP=1"
  else
    echo "FIXTURE_PROSE_SKIP=0"
  fi

  # --- 6. one row, several artifacts -------------------------------------
  run_tool --plan "$FIX/plan-multi-artifact.md" --lint-plan
  expect_rc 1 "multi-artifact/lint"
  expect_out "BAD_ARTIFACT:R1:" "multi-artifact/lint"
  expect_out "reason=multi" "multi-artifact/lint"
  if [ "$RC" = "1" ] && printf '%s\n' "$OUT" | grep -qF 'BAD_ARTIFACT:R1:' \
     && printf '%s\n' "$OUT" | grep -qF 'reason=multi'; then
    echo "FIXTURE_MULTI_ARTIFACT=1"
  else
    echo "FIXTURE_MULTI_ARTIFACT=0"
  fi

  # --- 7. aggregate + per-platform granularity in one row ----------------
  run_tool --plan "$FIX/plan-granularity.md" --lint-plan
  expect_rc 1 "granularity/lint"
  expect_out "INCONSISTENT_GRANULARITY:R1:" "granularity/lint"
  if [ "$RC" = "1" ] && printf '%s\n' "$OUT" | grep -qF 'INCONSISTENT_GRANULARITY:R1:'; then
    echo "FIXTURE_GRANULARITY=1"
  else
    echo "FIXTURE_GRANULARITY=0"
  fi

  # --- extra invariants (no dedicated token): checklist + clean lint ------
  run_tool --plan "$FIX/plan-ok.md" --checklist
  expect_rc 0 "ok/checklist"
  expect_out "CHECKLIST:R1|scripts/tests/fixtures/contract-tokens/artifact-ok.txt|" "ok/checklist"
  expect_out "FIXTURE_ALPHA=1 FIXTURE_BETA=2" "ok/checklist"
  run_tool --plan "$FIX/plan-ok.md" --lint-plan
  expect_rc 0 "ok/lint"
  expect_out "LINT: PASS" "ok/lint"
  run_tool --plan "$FIX/plan-prose.md" --lint-plan
  expect_rc 0 "prose/lint"
  expect_out "PROSE_ROW:R1" "prose/lint"
fi

echo "SELFTEST_EXIT=$FAIL"
if [ "$FAIL" = "0" ]; then
  verify_lib_result pass
  exit 0
fi
verify_lib_result fail
exit 1
