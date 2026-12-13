#!/usr/bin/env bash
# test_check_test_skips.sh — self-test for scripts/check-test-skips.sh (#3358 R1)
#
# 7 个合成夹具覆盖全部判定分支：
#   guarded-if      skip 位于 if 块内                 → exit 0 / GUARDED=1
#   skipif-func     skip 位于 skipIf* helper 内        → exit 0 / GUARDED=1
#   unguarded       顶层无条件占位 skip                → exit 1 / VIOLATIONS=1
#   allow           skip 上方有 // test-skip:allow     → exit 0 / ALLOWED=1
#   baseline        skip 命中 --baseline-file          → exit 0 / BASELINED=1
#   else-branch     skip 位于 else 块内                → exit 0 / GUARDED=1
#   env-condition   skip 位于 env 条件分支内           → exit 0 / GUARDED=1
#
# Usage: bash scripts/tests/test_check_test_skips.sh [--keep]
#        每次新建 7 个合成夹具，红绿断言直接比对守卫的退出码与计数 token。
#
# Output tokens（#3358 R1 Evidence Contract）：
#   R1_SELFTEST_CASES=7  R1_SELFTEST_PASS=7  R1_SELFTEST_FAIL=0  R1_SELFTEST_EXIT=0
#   R1_GUARDED_EXIT=0  R1_UNGUARDED_EXIT=1  R1_UNGUARDED_MARKERS=1
#   R1_ALLOW_EXIT=0  R1_BASELINE_EXIT=0
# Exit: 0 全部通过 / 1 有用例失败 / 2 环境错误
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
GUARD="$REPO_ROOT/scripts/check-test-skips.sh"

KEEP=0
[ "${1:-}" = "--keep" ] && KEEP=1

[ -x "$GUARD" ] || { echo "ERROR:guard not executable: $GUARD" >&2; exit 2; }

WORK="$(mktemp -d "$REPO_ROOT/tmp/test-check-test-skips.XXXXXX")" || {
  echo "ERROR:cannot create tmp fixture dir" >&2
  exit 2
}
cleanup() {
  if [ "$KEEP" = "1" ]; then
    echo "KEPT:$WORK"
  else
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

mkfixture() { # <name> <body>
  mkdir -p "$WORK/$1/handlers"
  cat > "$WORK/$1/handlers/sample_test.go" <<EOF
package handlers

import (
	"os"
	"testing"
)

$2
EOF
}

mkfixture guarded-if 'func TestGuardedIf(t *testing.T) {
	if os.Getenv("NOPE") == "" {
		t.Skip("env missing")
	}
}'

mkfixture skipif-func 'func skipIfNothing(t *testing.T) {
	// guard helper: caller decides
	t.Skip("nothing to do")
}

func TestUsesHelper(t *testing.T) {
	skipIfNothing(t)
}'

mkfixture unguarded 'func TestPlaceholder(t *testing.T) {
	t.Skip("not yet implemented")
}'

mkfixture allow 'func TestAllowedPlaceholder(t *testing.T) {
	// test-skip:allow upstream fixture lands next sprint (#3358)
	t.Skip("blocked by fixture")
}'

mkfixture baseline 'func TestBaselined(t *testing.T) {
	t.Skip("known unguarded, baselined during S1")
}'

mkfixture else-branch 'func TestElseBranch(t *testing.T) {
	ready := os.Getenv("READY")
	if ready != "" {
		t.Log("ready")
	} else {
		t.Skip("not ready")
	}
}'

mkfixture env-condition 'func TestEnvCondition(t *testing.T) {
	if os.Getenv("BEACONIAM_INTERNAL_URL") == "" {
		t.Skip("BEACONIAM_INTERNAL_URL not set")
	}
}'

printf 'handlers/sample_test.go:TestBaselined\n' > "$WORK/baseline.txt"

CASES=0
PASS=0
FAIL=0

run_guard() { # <fixture> [extra args...] -> sets GUARD_OUT / GUARD_RC
  local fx="$1"; shift
  GUARD_OUT="$(bash "$GUARD" --root "$WORK/$fx" "$@" 2>&1)"
  GUARD_RC=$?
}

token() { printf '%s\n' "$GUARD_OUT" | sed -n "s/^$1=//p" | head -1; }

assert_case() { # <label> <condition-result 0|1>
  CASES=$((CASES + 1))
  if [ "$2" = "0" ]; then
    PASS=$((PASS + 1))
    printf 'CASE:%s:PASS\n' "$1"
  else
    FAIL=$((FAIL + 1))
    printf 'CASE:%s:FAIL\n' "$1"
  fi
}

# 1 guarded-if
run_guard guarded-if
if [ "$GUARD_RC" = "0" ] && [ "$(token GUARDED)" = "1" ]; then assert_case guarded-if 0; else assert_case guarded-if 1; fi
R1_GUARDED_EXIT=$GUARD_RC

# 2 skipIf helper
run_guard skipif-func
if [ "$GUARD_RC" = "0" ] && [ "$(token GUARDED)" = "1" ]; then assert_case skipif-func 0; else assert_case skipif-func 1; fi

# 3 unguarded
run_guard unguarded
R1_UNGUARDED_EXIT=$GUARD_RC
R1_UNGUARDED_MARKERS="$(printf '%s\n' "$GUARD_OUT" | grep -c '^VIOLATION:')"
if [ "$GUARD_RC" = "1" ] && [ "$(token VIOLATIONS)" = "1" ] && [ "$R1_UNGUARDED_MARKERS" = "1" ]; then
  assert_case unguarded 0
else
  assert_case unguarded 1
fi

# 4 allow marker
run_guard allow
R1_ALLOW_EXIT=$GUARD_RC
if [ "$GUARD_RC" = "0" ] && [ "$(token ALLOWED)" = "1" ]; then assert_case allow 0; else assert_case allow 1; fi

# 5 baseline
run_guard baseline --baseline-file "$WORK/baseline.txt"
R1_BASELINE_EXIT=$GUARD_RC
if [ "$GUARD_RC" = "0" ] && [ "$(token BASELINED)" = "1" ]; then assert_case baseline 0; else assert_case baseline 1; fi

# 6 else branch
run_guard else-branch
if [ "$GUARD_RC" = "0" ] && [ "$(token GUARDED)" = "1" ]; then assert_case else-branch 0; else assert_case else-branch 1; fi

# 7 env condition
run_guard env-condition
if [ "$GUARD_RC" = "0" ] && [ "$(token GUARDED)" = "1" ]; then assert_case env-condition 0; else assert_case env-condition 1; fi

R1_SELFTEST_EXIT=0
[ "$FAIL" -eq 0 ] || R1_SELFTEST_EXIT=1

printf 'R1_SELFTEST_CASES=%d\n' "$CASES"
printf 'R1_SELFTEST_PASS=%d\n' "$PASS"
printf 'R1_SELFTEST_FAIL=%d\n' "$FAIL"
printf 'R1_SELFTEST_EXIT=%d\n' "$R1_SELFTEST_EXIT"
printf 'R1_GUARDED_EXIT=%d\n' "$R1_GUARDED_EXIT"
printf 'R1_UNGUARDED_EXIT=%d\n' "$R1_UNGUARDED_EXIT"
printf 'R1_UNGUARDED_MARKERS=%d\n' "$R1_UNGUARDED_MARKERS"
printf 'R1_ALLOW_EXIT=%d\n' "$R1_ALLOW_EXIT"
printf 'R1_BASELINE_EXIT=%d\n' "$R1_BASELINE_EXIT"

exit "$R1_SELFTEST_EXIT"
