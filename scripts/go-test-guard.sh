#!/usr/bin/env bash
# go-test-guard.sh — 「这次到底跑了几个用例」的唯一判据（#2852 / #2918）。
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
#   source scripts/go-test-guard.sh          # 启用 go() 运行期包装器（#2918）
#   gtg_require_ran <log-file> [label]       # 既有 verbose 判据（#2852）
#   gtg_verify_log  <log-file> [label]       # 三形态判据 verbose/json/non-verbose（#2918）
#   bash scripts/go-test-guard.sh --log <log-file> [label]
#   bash scripts/go-test-guard.sh --self-test
#
# 判据（#2852 Rev.2 / D9 + #2918 D3/D4/D5）
#   RUN      = 匹配 '^=== +RUN +(Test|Example|Benchmark)' 的行数
#   TERM     = 匹配 '^ *--- +(PASS|FAIL|SKIP): ' 的行数
#   PASSED   = 匹配 '^ *--- +PASS: ' 的行数
#   SKIPPED  = 匹配 '^ *--- +SKIP: ' 的行数
#   TESTS_EXECUTED = RUN > 0 ? RUN : (TERM > 0 ? TERM : 0)
#   TESTS_EXECUTED = 0                     -> FAIL（零用例：死选择器 / 包空跑）
#   TESTS_PASSED = 0 且 TESTS_SKIPPED > 0  -> FAIL（全 skip：一条断言都没跑，同族假绿）
#   TESTS_PASSED = 0 且 TESTS_SKIPPED = 0  -> FAIL（无通过用例）
#   TESTS_PASSED > 0                       -> PASS
#   失败时打印 TESTS_EXECUTED/TESTS_PASSED/TESTS_SKIPPED 与
#   `# RESULT: FAIL (<label>: <reason>)`，返回 1。
#
#   非 verbose 日志（#2918 D3）：`[no tests to run]` 覆盖全部 `ok` 行、或全部为
#   `[no test files]`、或无任何 `ok` 行 ⇒ FAIL；存在 ≥1 条不含这些标记的 `ok` 行 ⇒ PASS。
#   `go test -json` 日志按 `"Action":"pass"` 事件计数。
#   编译冒烟（`-run '^$'` / `-c` / `-o`）显式豁免并打印
#   `ZERO_CASE_GUARD: exempt (compile-smoke)`（#2918 D4）。
#
#   说明：两个来源取大是为了兼容「有 --- PASS: 但没有 === RUN」的日志形态
#   （例如被去掉 -v 的缓存命中日志）；合成自检（--self-test）覆盖三种极性：
#   零匹配（FAIL）、真用例（PASS）、全 skip（FAIL）。
#
# 运行期包装器（#2918 D2）
#   source 后定义并导出 go() 包装器：只拦截 `go test`，其余子命令原样透传；
#   测试输出旁路复制到 $GTG_LOG_DIR（默认 ${TMPDIR:-/tmp}/gtg）后交给
#   gtg_verify_log 判定，返回「测试退出码或守卫失败」。
#   GTG_DISABLE=1 关闭包装器，GTG_WRAP_ACTIVE=1 防止重入，GTG_KEEP_LOG=1 保留日志。
#   source 不改变调用方的 shell 选项（进入/退出各快照一次，见 D6）。

# --- source 语义：快照调用方 shell 选项，导出函数后原样恢复（#2918 D6） ---
# 不能用 `$(set +o)` 快照：bash 在命令替换子 shell 里关闭 errexit，快照会变成
# `set +o errexit`，恢复时反而**关掉**调用方的 -e（#2918 Round 1 audit Bug 2）。
# `$-` 是同一 shell 的直接展开；pipefail 用 `[[ -o pipefail ]]` 读取，同样不经过子 shell。
GTG_ENTRY_FLAGS=""
GTG_ENTRY_PIPEFAIL=0
if [ "${BASH_SOURCE[0]}" != "${0}" ]; then
  GTG_ENTRY_FLAGS="$-"
  [[ -o pipefail ]] && GTG_ENTRY_PIPEFAIL=1
  set +eu
fi
set -o pipefail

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

# 通过 / 跳过计数（#2852 Rev.2：全 skip 也是假绿，必须单独判）。
gtg_tests_passed() { # <log-file>
  if [ ! -f "$1" ]; then
    printf '0'
    return 0
  fi
  gtg_count_matches "$1" '^ *--- +PASS: '
}

gtg_tests_skipped() { # <log-file>
  if [ ! -f "$1" ]; then
    printf '0'
    return 0
  fi
  gtg_count_matches "$1" '^ *--- +SKIP: '
}

# 断言日志里至少执行且通过了用例；零用例 / 全 skip -> 明确 FAIL。
gtg_require_ran() { # <log-file> [label]
  local log="$1" label="${2:-log}" n p s reason
  n="$(gtg_tests_executed "$log")"
  p="$(gtg_tests_passed "$log")"
  s="$(gtg_tests_skipped "$log")"
  printf 'TESTS_EXECUTED=%s\n' "${n:-0}"
  printf 'TESTS_PASSED=%s\n' "${p:-0}"
  printf 'TESTS_SKIPPED=%s\n' "${s:-0}"
  if [ "${n:-0}" -le 0 ]; then
    reason="zero test cases executed — stale selector or empty run"
  elif [ "${p:-0}" -le 0 ] && [ "${s:-0}" -gt 0 ]; then
    reason="all executed test cases were skipped — zero assertions ran"
  elif [ "${p:-0}" -le 0 ]; then
    reason="no passing test case in the run log"
  else
    return 0
  fi
  printf '# RESULT: FAIL (%s: %s)\n' "$label" "$reason"
  return 1
}

# 三形态判据（#2918）：verbose / json / non-verbose 都要求「至少一条真实用例跑过」。
gtg_verify_log() { # <log-file> [label]
  local log="${1:-}" label="${2:-log}" reason mode
  if [ ! -f "$log" ]; then
    printf 'TESTS_EXECUTED=0\nTESTS_PASSED=0\nTESTS_SKIPPED=0\n'
    printf 'ZERO_CASE_GUARD=FAIL\n'
    printf '# RESULT: FAIL (%s: guard log missing)\n' "$label"
    return 1
  fi

  if grep -qE '"Action"[[:space:]]*:[[:space:]]*"pass"' "$log" 2>/dev/null && \
     grep -qE '"Test"[[:space:]]*:' "$log" 2>/dev/null; then
    mode=json
  elif grep -qE '^ *--- +(PASS|FAIL|SKIP): |^=== +RUN +(Test|Example|Benchmark)' "$log" 2>/dev/null; then
    mode=verbose
  else
    mode=non-verbose
  fi

  if [ "$mode" = "verbose" ]; then
    gtg_require_ran "$log" "$label"
    local rc=$?
    if [ "$rc" -eq 0 ]; then
      printf 'ZERO_CASE_GUARD=PASS\n'
    else
      printf 'ZERO_CASE_GUARD=FAIL\n'
    fi
    printf 'GUARD_LOG_MODE=%s\n' "$mode"
    return "$rc"
  fi

  if [ "$mode" = "json" ]; then
    local jpass jskip jfail jexec
    jpass="$(gtg_count_matches "$log" '"Action"[[:space:]]*:[[:space:]]*"pass".*"Test"[[:space:]]*:')"
    jfail="$(gtg_count_matches "$log" '"Action"[[:space:]]*:[[:space:]]*"fail".*"Test"[[:space:]]*:')"
    jskip="$(gtg_count_matches "$log" '"Action"[[:space:]]*:[[:space:]]*"skip".*"Test"[[:space:]]*:')"
    jexec=$((jpass + jfail + jskip))
    printf 'TESTS_EXECUTED=%s\n' "$jexec"
    printf 'TESTS_PASSED=%s\n' "$jpass"
    printf 'TESTS_SKIPPED=%s\n' "$jskip"
    printf 'GUARD_LOG_MODE=%s\n' "$mode"
    if [ "$jexec" -le 0 ]; then
      reason="zero test cases executed — stale selector or empty run"
    elif [ "$jpass" -le 0 ] && [ "$jskip" -gt 0 ]; then
      reason="all executed test cases were skipped — zero assertions ran"
    elif [ "$jpass" -le 0 ]; then
      reason="no passing test case in the run log"
    else
      printf 'ZERO_CASE_GUARD=PASS\n'
      return 0
    fi
    printf 'ZERO_CASE_GUARD=FAIL\n'
    printf '# RESULT: FAIL (%s: %s)\n' "$label" "$reason"
    return 1
  fi

  # non-verbose（#2918 D3）：只能看包级 ok 行。`[no tests to run]` / `[no test files]`
  # 都不是「跑过用例」，因此必须判 FAIL。
  local ok_all ok_real no_tests no_files
  ok_all="$(gtg_count_matches "$log" '^ok[[:space:]]')"
  no_tests="$(gtg_count_matches "$log" '\[no tests to run\]')"
  no_files="$(gtg_count_matches "$log" '\[no test files\]')"
  ok_real="$(grep -E '^ok[[:space:]]' "$log" 2>/dev/null | grep -vcE '\[no tests to run\]|\[no test files\]' || true)"
  case "${ok_real:-}" in
    ''|*[!0-9]*) ok_real=0 ;;
  esac
  printf 'TESTS_EXECUTED=%s\n' "$ok_real"
  printf 'TESTS_PASSED=%s\n' "$ok_real"
  printf 'TESTS_SKIPPED=0\n'
  printf 'NONVERBOSE_OK_LINES=%s\n' "$ok_all"
  printf 'NONVERBOSE_NO_TESTS_TO_RUN=%s\n' "$no_tests"
  printf 'NONVERBOSE_NO_TEST_FILES=%s\n' "$no_files"
  printf 'GUARD_LOG_MODE=%s\n' "$mode"
  if [ "$ok_all" -le 0 ]; then
    reason="no package ok line in the run log"
  elif [ "$ok_real" -le 0 ]; then
    reason="no test cases executed — every package reported [no tests to run]/[no test files]"
  else
    printf 'ZERO_CASE_GUARD=PASS\n'
    return 0
  fi
  printf 'ZERO_CASE_GUARD=FAIL\n'
  printf '# RESULT: FAIL (%s: %s)\n' "$label" "$reason"
  return 1
}

# 运行期包装器（#2918 D2）：只拦截 `go test`，其余子命令原样透传。
go() {
  if [ "${GTG_DISABLE:-0}" = "1" ] || [ "${1:-}" != "test" ] || [ -n "${GTG_WRAP_ACTIVE:-}" ]; then
    command go "$@"
    return $?
  fi

  local args=("$@") i=1 val="" n=0 compile_smoke=0
  n="${#args[@]}"
  while [ "$i" -lt "$n" ]; do
    case "${args[$i]:-}" in
      -run=*)
        val="${args[$i]#-run=}"
        case "$val" in '^$'|'^^$') compile_smoke=1 ;; esac
        ;;
      -run)
        val="${args[$((i + 1))]:-}"
        case "$val" in '^$'|'^^$') compile_smoke=1 ;; esac
        i=$((i + 1))
        ;;
      -c|-o|-o=*) compile_smoke=1 ;;
    esac
    i=$((i + 1))
  done

  if [ "$compile_smoke" = "1" ]; then
    GTG_WRAP_ACTIVE=1 command go "$@"
    local exempt_rc=$?
    printf 'ZERO_CASE_GUARD: exempt (compile-smoke)\n'
    return "$exempt_rc"
  fi

  local logdir="${GTG_LOG_DIR:-${TMPDIR:-/tmp}/gtg}"
  mkdir -p "$logdir" 2>/dev/null || logdir="${TMPDIR:-/tmp}"
  local log rc
  log="$(mktemp "$logdir/go-test.XXXXXX.log" 2>/dev/null || true)"
  if [ -z "$log" ]; then
    log="$logdir/go-test.$$.log"
  fi

  GTG_WRAP_ACTIVE=1 command go "$@" | tee "$log"
  rc=${PIPESTATUS[0]}
  printf 'ZERO_CASE_GUARD_LOG=%s\n' "$log"
  gtg_verify_log "$log" "go-test" || rc=1
  [ "${GTG_KEEP_LOG:-0}" = "1" ] || rm -f "$log" 2>/dev/null || true
  return "$rc"
}
export -f go 2>/dev/null || GTG_FUNCTION_EXPORT=unavailable
# child bash（`heavy-run.sh` → `heavy-lock.sh` 的 `bash -c`、以及显式 `bash -c "go test …"`）
# 只继承**导出**的函数：只导出 go 会让 go() 在 child 里调用 helper 时报
# `gtg_verify_log: command not found`，进而把通过的测试强制判成失败
# （#2918 Round 1 audit Bug 1）。判据只有这一份，child 侧不得复制。
for _gtg_fn in gtg_verify_log gtg_require_ran gtg_count_matches gtg_tests_executed gtg_tests_passed gtg_tests_skipped; do
  export -f "$_gtg_fn" 2>/dev/null || GTG_FUNCTION_EXPORT=unavailable
done
unset _gtg_fn

gtg_usage() {
  sed -n '2,60p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

# 合成日志红绿自检：零匹配日志必须判 FAIL，真用例日志必须判 PASS。
gtg_self_test() {
  local root dir a b c rc_zero rc_real rc_skip zero_fail=0 real_pass=0 skip_fail=0
  local skip_passed=0 skip_skipped=0
  root="${GTG_TMP_ROOT:-}"
  if [ -z "$root" ]; then
    root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)/tmp"
  fi
  mkdir -p "$root" || return 2
  dir="$(mktemp -d "$root/gtg-selftest.XXXXXX")" || return 2
  a="$dir/zero-match.log"
  b="$dir/real-tests.log"
  c="$dir/all-skipped.log"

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

  # 形态 C：用例存在但全部 skip（零断言）。#2852 Rev.2 / D9。
  {
    printf '=== RUN   TestSkippedOnly\n'
    printf -- '--- SKIP: TestSkippedOnly (0.00s)\n'
    printf 'PASS\n'
    printf 'ok  \ttuneloop-backend/handlers\t0.014s\n'
  } > "$c"

  gtg_require_ran "$a" "selftest-zero-match" > /dev/null 2>&1
  rc_zero=$?
  gtg_require_ran "$b" "selftest-real-tests" > /dev/null 2>&1
  rc_real=$?
  gtg_require_ran "$c" "selftest-all-skipped" > /dev/null 2>&1
  rc_skip=$?

  [ "$rc_zero" -ne 0 ] && zero_fail=1
  [ "$rc_real" -eq 0 ] && real_pass=1
  [ "$rc_skip" -ne 0 ] && skip_fail=1
  skip_passed="$(gtg_tests_passed "$c")"
  skip_skipped="$(gtg_tests_skipped "$c")"

  printf 'SYNTHETIC_ZERO_LOG_TESTS_EXECUTED=%s\n' "$(gtg_tests_executed "$a")"
  printf 'SYNTHETIC_REAL_LOG_TESTS_EXECUTED=%s\n' "$(gtg_tests_executed "$b")"
  printf 'SYNTHETIC_SKIPPED_LOG_TESTS_EXECUTED=%s\n' "$(gtg_tests_executed "$c")"
  printf 'ZERO_TESTS_FAIL=%s\n' "$zero_fail"
  printf 'ZERO_TESTS_EXIT=%s\n' "$rc_zero"
  printf 'REAL_TESTS_PASS=%s\n' "$real_pass"
  printf 'REAL_TESTS_EXIT=%s\n' "$rc_real"
  printf 'ALL_SKIPPED_FAIL=%s\n' "$skip_fail"
  printf 'ALL_SKIPPED_EXIT=%s\n' "$rc_skip"
  printf 'SKIPPED_FIXTURE_PASSED=%s\n' "$skip_passed"
  printf 'SKIPPED_FIXTURE_SKIPPED=%s\n' "$skip_skipped"

  rm -rf "$dir"

  if [ "$zero_fail" -eq 1 ] && [ "$real_pass" -eq 1 ] && [ "$skip_fail" -eq 1 ]; then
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
      gtg_verify_log "$2" "${3:-log}"
      ;;
    --self-test) gtg_self_test ;;
    -h|--help) gtg_usage; return 0 ;;
    *)
      echo "usage: $0 --log <log-file> [label] | --self-test" >&2
      return 2
      ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  gtg_main "$@"
  exit $?
fi

# 恢复调用方 shell 选项（#2918 D6）；本文件不得改变调用方语义。
if [ -n "${GTG_ENTRY_FLAGS:-}" ]; then
  case "$GTG_ENTRY_FLAGS" in *e*) set -e ;; *) set +e ;; esac
  case "$GTG_ENTRY_FLAGS" in *u*) set -u ;; *) set +u ;; esac
  case "$GTG_ENTRY_FLAGS" in *f*) set -f ;; *) set +f ;; esac
  if [ "${GTG_ENTRY_PIPEFAIL:-0}" = "1" ]; then set -o pipefail; else set +o pipefail; fi
  unset GTG_ENTRY_FLAGS GTG_ENTRY_PIPEFAIL
fi
