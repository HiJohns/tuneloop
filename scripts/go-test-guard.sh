#!/usr/bin/env bash
# go-test-guard.sh — 「这次到底跑了几个用例」的唯一判据（#2852）。
#
# 背景：`go test -run '<selector>'` 的选择器零匹配时并不会失败，而是打印
#   ok  <pkg>  [no tests to run]
# 并 exit 0。执行器用 `| tee $art` + `PIPESTATUS[0]` 取退出码，于是产物里没有
# 任何 `--- PASS:` 行，却仍然「绿色」。用例改名后选择器就变成死选择器，历史
# 产物里又留着改名前的 PASS 行，于是「产物绿」和「今天真跑过」无法从产物本身
# 区分（#2375 R5 / #2461 R6,R7 即此类）。
#
# 本守卫只回答一个问题：日志里到底有没有用例被执行。判据全部来自日志计数，
# 不看调用方的退出码，也不解析选择器文本。
#
# 用法
#   source scripts/go-test-guard.sh && gtg_require_ran <log-file> [label]
#   bash scripts/go-test-guard.sh --log <log-file> [label]
#   bash scripts/go-test-guard.sh --self-test
#
# 判据
#   RUN  = 匹配 '^=== +RUN +(Test|Example|Benchmark)' 的行数
#   TERM = 匹配 '^ *--- +(PASS|FAIL|SKIP): ' 的行数
#   TESTS_EXECUTED = RUN > 0 ? RUN : (TERM > 0 ? TERM : 0)
#   TESTS_EXECUTED = 0 -> 打印 TESTS_EXECUTED=0，返回 1（调用方必须判失败）
#   TESTS_EXECUTED > 0 -> 打印 TESTS_EXECUTED=<n>，返回 0
#
# 说明：两个来源取大是为了兼容「有 --- PASS: 但没有 === RUN」的日志形态
# （例如被去掉 -v 的缓存命中日志）；合成自检（--self-test）同时覆盖两种极性。
set -uo pipefail

# 计数匹配行；grep -c 在 0 命中时返回 1，这里统一归一为纯数字。
gtg_count_matches() { # <file> <extended-regex>
  local n
  n="$(grep -cE "$2" "$1" 2>/dev/null || true)"
  case "${n:-}" in
    ''|*[!0-9]*) n=0 ;;
  esac
  printf '%s' "$n"
}

# 从日志推导被执行用例数（RUN 与 TERM 双来源取大）。
gtg_tests_executed() { # <log-file>
  local log="$1" run term
  if [ ! -f "$log" ]; then
    printf '0'
    return 0
  fi
  run="$(gtg_count_matches "$log" '^=== +RUN +(Test|Example|Benchmark)')"
  term="$(gtg_count_matches "$log" '^ *--- +(PASS|FAIL|SKIP): ')"
  if [ "$run" -gt 0 ]; then
    printf '%s' "$run"
  else
    printf '%s' "$term"
  fi
}

# 断言日志里至少执行了一个用例；零用例 -> 明确 FAIL。
gtg_require_ran() { # <log-file> [label]
  local log="$1" label="${2:-log}" n
  n="$(gtg_tests_executed "$log")"
  if [ "${n:-0}" -le 0 ]; then
    printf 'TESTS_EXECUTED=0\n'
    printf '# RESULT: FAIL (%s: zero test cases executed — stale selector or empty run)\n' "$label"
    return 1
  fi
  printf 'TESTS_EXECUTED=%s\n' "$n"
  return 0
}

gtg_usage() {
  sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

# 合成日志红绿自检：零匹配日志必须判 FAIL，真用例日志必须判 PASS。
gtg_self_test() {
  local root dir a b rc_zero rc_real zero_fail=0 real_pass=0
  root="${GTG_TMP_ROOT:-}"
  if [ -z "$root" ]; then
    root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)/tmp"
  fi
  mkdir -p "$root" || return 2
  dir="$(mktemp -d "$root/gtg-selftest.XXXXXX")" || return 2
  a="$dir/zero-match.log"
  b="$dir/real-tests.log"

  # 形态 A：选择器零匹配 —— go test 的真实输出，exit 0，但没有任何用例。
  {
    printf 'ok  \ttuneloop-backend/handlers\t0.012s [no tests to run]\n'
  } > "$a"

  # 形态 B：真有用例执行。
  {
    printf '=== RUN   TestSynthetic\n'
    printf -- '--- PASS: TestSynthetic (0.00s)\n'
    printf 'PASS\n'
    printf 'ok  \ttuneloop-backend/handlers\t0.013s\n'
  } > "$b"

  gtg_require_ran "$a" "selftest-zero-match" > /dev/null 2>&1
  rc_zero=$?
  gtg_require_ran "$b" "selftest-real-tests" > /dev/null 2>&1
  rc_real=$?

  [ "$rc_zero" -ne 0 ] && zero_fail=1
  [ "$rc_real" -eq 0 ] && real_pass=1

  printf 'SYNTHETIC_ZERO_LOG_TESTS_EXECUTED=%s\n' "$(gtg_tests_executed "$a")"
  printf 'SYNTHETIC_REAL_LOG_TESTS_EXECUTED=%s\n' "$(gtg_tests_executed "$b")"
  printf 'ZERO_TESTS_FAIL=%s\n' "$zero_fail"
  printf 'ZERO_TESTS_EXIT=%s\n' "$rc_zero"
  printf 'REAL_TESTS_PASS=%s\n' "$real_pass"
  printf 'REAL_TESTS_EXIT=%s\n' "$rc_real"

  rm -rf "$dir"

  if [ "$zero_fail" -eq 1 ] && [ "$real_pass" -eq 1 ]; then
    printf 'SELFTEST=PASS\n'
    return 0
  fi
  printf 'SELFTEST=FAIL\n'
  return 1
}

gtg_main() {
  local mode="${1:-}"
  case "$mode" in
    --log)
      if [ -z "${2:-}" ]; then
        echo "ERROR: --log requires a log file" >&2
        return 2
      fi
      gtg_require_ran "$2" "${3:-log}"
      ;;
    --self-test) gtg_self_test ;;
    -h|--help) gtg_usage; return 0 ;;
    *)
      echo "usage: $0 --log <log-file> [label] | --self-test" >&2
      return 2
      ;;
  esac
}

# 被 source 时只导出函数，不执行主流程。
if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  gtg_main "$@"
  exit $?
fi
