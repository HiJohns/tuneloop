#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2946.sh — evidence executor for #2946
# (api-endpoint-check --check silently accepted references without /api prefix).
#
# Modes: r0 | r1 | r2 | r3   (no argument = all four, sequentially)
#
# Every mode prints a provenance header first
#   # build=1.0.<fix-short> # commit=<fix-sha> # dirty=<true|false>
# and only machine-checkable tokens afterwards (pre-ready P20: no raw test logs,
# no local full-suite traces).
#
# Usage: bash scripts/verify-2946.sh [r0|r1|r2|r3]
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

CHECK="$ROOT/scripts/api-endpoint-check.sh"
FIX="$ROOT/scripts/tests/fixtures/api-endpoint-check"
MAIN_GO="$FIX/main.go.fixture"
TESTS="$ROOT/scripts/tests/test_api_endpoint_check.sh"

FIX_SHA="$(git rev-parse HEAD)"
FIX_SHORT="$(git rev-parse --short=10 HEAD)"
BUILD_TAG="1.0.${FIX_SHORT}"
DIRTY="false"
if [ -n "$(git status --porcelain --untracked-files=no -- scripts AGENTS.md docs 2>/dev/null)" ]; then
  DIRTY="true"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/verify-2946.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

header() { printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD_TAG" "$FIX_SHA" "$DIRTY"; }

# run_check FILE [extra args...] -> sets RC, OUT
run_check() {
  local file="$1"; shift
  OUT="$(bash "$CHECK" --check "$file" --main-go "$MAIN_GO" "$@" 2>&1)"
  RC=$?
}

# token NAME VALUE — assert and print
FAILS=0
tok() {
  local name="$1" want="$2" got="$3"
  printf '%s=%s\n' "$name" "$got"
  [ "$got" = "$want" ] || FAILS=$((FAILS + 1))
}

footer() {
  if [ "$FAILS" = "0" ] && [ "$DIRTY" = "false" ]; then
    printf 'VERIFY_FAIL=%d\n# RESULT=PASS\n' "$FAILS"
    return 0
  fi
  printf 'VERIFY_FAIL=%d\n# RESULT=FAIL\n' "$FAILS"
  return 1
}

# ------------------------------------------------------------------ r0 red/green
r0() {
  header
  local base old_script="$WORK/api-endpoint-check.old.sh"
  base="${BASE:-$(git merge-base HEAD origin/develop)}"
  if ! git show "${base}:scripts/api-endpoint-check.sh" > "$old_script" 2>/dev/null; then
    echo "OLD_SCRIPT_MISSING=1"
    FAILS=$((FAILS + 1))
    footer
    return 1
  fi
  chmod +x "$old_script"

  local old_out old_rc new_out new_rc
  old_out="$(bash "$old_script" --check "$FIX/doc-no-prefix.md" --main-go "$MAIN_GO" 2>&1)"
  old_rc=$?
  new_out="$(bash "$CHECK" --check "$FIX/doc-no-prefix.md" --main-go "$MAIN_GO" 2>&1)"
  new_rc=$?

  local old_total old_bad new_total new_bad
  old_total="$(printf '%s\n' "$old_out" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p' | tail -1)"
  old_bad="$(printf '%s\n' "$old_out" | grep -c '^BAD_PREFIX: ' || true)"
  new_total="$(printf '%s\n' "$new_out" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p' | tail -1)"
  new_bad="$(printf '%s\n' "$new_out" | grep -c '^BAD_PREFIX: ' || true)"

  tok OLD_EXIT 0 "$old_rc"
  tok OLD_TOTAL 0 "${old_total:-MISSING}"
  tok OLD_BAD 0 "${old_bad:-MISSING}"
  tok NEW_EXIT 1 "$new_rc"
  tok NEW_TOTAL 2 "${new_total:-MISSING}"
  tok NEW_BAD 2 "${new_bad:-MISSING}"
  footer
}

# --------------------------------------------------------------- r1 prefix matrix
r1() {
  header
  run_check "$FIX/doc-no-prefix.md"
  tok NOPREFIX_EXIT 1 "$RC"
  tok NOPREFIX_BAD 2 "$(printf '%s\n' "$OUT" | grep -c '^BAD_PREFIX: ' || true)"
  tok NOPREFIX_UNKNOWN 2 "$(printf '%s\n' "$OUT" | sed -n 's/.*UNKNOWN=\([0-9]*\).*/\1/p' | tail -1)"

  cat > "$WORK/mixed.md" <<'EOF'
`GET /api/users`
`PUT /addresses`
EOF
  run_check "$WORK/mixed.md"
  tok MIXED_OK 1 "$(printf '%s\n' "$OUT" | sed -n 's/^OK=\([0-9]*\).*/\1/p' | tail -1)"
  tok MIXED_UNKNOWN 1 "$(printf '%s\n' "$OUT" | sed -n 's/.*UNKNOWN=\([0-9]*\).*/\1/p' | tail -1)"

  : > "$WORK/empty.md"
  run_check "$WORK/empty.md"
  tok EMPTY_EXIT 1 "$RC"
  tok EMPTY_WARN 1 "$(printf '%s\n' "$OUT" | grep -c '^WARN:NO_ENDPOINTS_FOUND$' || true)"
  tok EMPTY_SUMMARY 0 "$(printf '%s\n' "$OUT" | grep -c '^OK=' || true)"

  printf '# prose only\n\nnothing to see here.\n' > "$WORK/prose.md"
  run_check "$WORK/prose.md"
  tok PROSE_EXIT 1 "$RC"

  cat > "$WORK/url.md" <<'EOF'
See `GET https://example.test/api/users` for details.
`GET /api/users`
EOF
  run_check "$WORK/url.md"
  tok URL_EXIT 0 "$RC"
  tok URL_TOTAL 1 "$(printf '%s\n' "$OUT" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p' | tail -1)"

  cat > "$WORK/head.md" <<'EOF'
`HEAD /users`
EOF
  run_check "$WORK/head.md"
  tok HEAD_EXIT 1 "$RC"

  run_check "$FIX/doc-no-prefix.md" --quiet
  tok QUIET_BAD_PRINTED 1 "$(printf '%s\n' "$OUT" | grep -c '^BAD_PREFIX: ' | awk '{print ($1>0)?1:0}')"

  run_check "$FIX/doc-good.md"
  tok GOOD_EXIT 0 "$RC"
  footer
}

# ------------------------------------------------------------------ r2 regression
r2() {
  header
  local ex
  ex="$(bash "$CHECK" --extract --main-go "$MAIN_GO" 2>&1)"
  tok EXTRACT_TOTAL 5 "$(printf '%s\n' "$ex" | sed -n 's/^TOTAL=//p' | tail -1)"
  tok EXTRACT_NO_DOUBLE_PREFIX 1 "$(printf '%s\n' "$ex" | grep -c '/api/api' | awk '{print ($1==0)?1:0}')"

  local cov
  cov="$(bash "$CHECK" --coverage --doc "$FIX/doc-good.md" --main-go "$MAIN_GO" --json 2>&1)"
  tok COV_GOOD "$(printf '%s\n' "$cov" | sed -E 's/.*"covered":([0-9]+).*/\1/')/$(printf '%s\n' "$cov" | sed -E 's/.*"missing":([0-9]+).*/\1/')/$(printf '%s\n' "$cov" | sed -E 's/.*"stale":([0-9]+).*/\1/')/$(printf '%s\n' "$cov" | sed -E 's/.*"total":([0-9]+).*/\1/')" "5/0/0/5"

  local covnp
  covnp="$(bash "$CHECK" --coverage --doc "$FIX/doc-no-prefix.md" --main-go "$MAIN_GO" --json 2>&1)"
  tok COV_NOPREFIX_STALE 0 "$(printf '%s\n' "$covnp" | sed -E 's/.*"stale":([0-9]+).*/\1/')"

  local covreal sum
  covreal="$(bash "$CHECK" --coverage --json 2>&1)"
  sum="$(printf '%s\n' "$covreal" | sed -E 's/.*"covered":([0-9]+).*/\1/')"
  tok COV_REAL_SUM_OK 1 "$(if [ -n "$sum" ] && [ "$sum" -gt 0 ] 2>/dev/null; then echo 1; else echo 0; fi)"
  tok COV_JSON_PARSE_OK 1 "$(printf '%s\n' "$covreal" | jq -e . >/dev/null 2>&1 && echo 1 || echo 0)"

  run_check "$FIX/doc-good.md";            tok GOOD_EXIT 0 "$RC"
  run_check "$FIX/doc-unknown.md";         tok UNKNOWN_EXIT 1 "$RC"
  run_check "$FIX/doc-method-mismatch.md"; tok METHOD_MISMATCH_EXIT 1 "$RC"
  run_check "$FIX/doc-query.md";           tok QUERY_EXIT 0 "$RC"
  run_check "$FIX/doc-brace-param.md";     tok BRACE_EXIT 0 "$RC"
  footer
}

# --------------------------------------------------------------------- r3 suites
r3() {
  header
  local out rc
  out="$(bash "$TESTS" 2>&1)"; rc=$?
  tok TESTS_EXIT 0 "$rc"
  tok TESTS_PASSED 1 "$(printf '%s\n' "$out" | sed -n 's/^TESTS_PASSED=//p' | tail -1)"

  bash -n "$CHECK" >/dev/null 2>&1
  tok BASH_SYNTAX_OK 1 "$([ $? = 0 ] && echo 1 || echo 0)"

  local help
  help="$(bash "$CHECK" --help 2>&1)"
  tok HELP_BADPREFIX 1 "$(printf '%s\n' "$help" | grep -c 'BAD_PREFIX' | awk '{print ($1>0)?1:0}')"
  tok HELP_NOENDPOINTS 1 "$(printf '%s\n' "$help" | grep -c 'NO_ENDPOINTS_FOUND' | awk '{print ($1>0)?1:0}')"

  local agents
  agents="$(cat "$ROOT/AGENTS.md")"
  tok AGENTS_RULE_SECTION 1 "$(printf '%s\n' "$agents" | grep -c 'Endpoint Table Rule' | awk '{print ($1>0)?1:0}')"
  tok AGENTS_BADPREFIX_TOKEN 1 "$(printf '%s\n' "$agents" | grep -c 'BAD_PREFIX' | awk '{print ($1>0)?1:0}')"
  tok AGENTS_TOTALPOS_TOKEN 1 "$(printf '%s\n' "$agents" | grep -c 'TOTAL>0' | awk '{print ($1>0)?1:0}')"
  tok AGENTS_DEVIATION_SAMPLES 14 "$(printf '%s\n' "$agents" | awk '/本次实测的 14 条偏差/,/审计清单/' | grep -c '^| `')"
  footer
}

case "${1:-all}" in
  r0) r0 ;;
  r1) r1 ;;
  r2) r2 ;;
  r3) r3 ;;
  all)
    rc_total=0
    r0 || rc_total=1
    r1 || rc_total=1
    r2 || rc_total=1
    r3 || rc_total=1
    exit "$rc_total"
    ;;
  *) echo "usage: $0 [r0|r1|r2|r3]" >&2; exit 2 ;;
esac
