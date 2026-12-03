#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2896.sh — #2896 变量/返回值形态英文 message 盲区收口证据执行器。
#
# 用法：
#   bash scripts/verify-2896.sh r1   # 4 个盲区站点归零（SITES/ASCII_LEFT/ERR_ECHO_LEFT/LOG_KEPT）
#   bash scripts/verify-2896.sh r2   # 地址 / 证件照用例回归（码/状态不变）
#   bash scripts/verify-2896.sh r3   # 构建 + 编译冒烟
#   bash scripts/verify-2896.sh r4   # ASCII 类级闸不回归（--check NEW=0 / NEW_EXPR=0）
#   bash scripts/verify-2896.sh r1 r2 r3 r4
#
# 每个子命令只跑本行证据、断言 token，末行 `RESULT: PASS|FAIL`，exit 0/1。
# 首行 provenance：`# build=1.0.<fix-short> # commit=<40 位 sha> # dirty=false`
#   dirty 只统计**已跟踪文件**改动；证据文件生成时必然刚创建，不算脏。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2
export TMPDIR="${TMPDIR:-$ROOT/tmp}"
mkdir -p "$TMPDIR"

SCAN="$ROOT/scripts/scan-ascii-messages.sh"
HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
UA="backend/handlers/user_address.go"
UO="backend/handlers/user_onboarding.go"
NAMED_TESTS='^(TestUserAddress_Anonymous401|TestUserAddress_LoggedIn_CRUD|TestUserAddress_ShadowUserAutoCreated|TestUploadIDPhoto_SecondDocTriggersReview|TestIdPhotoUploadPersistsAndDeletes)$'

usage() { sed -n '2,14p' "${BASH_SOURCE[0]}"; }

provenance() {
  local head short dirty
  head="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
  short="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
  if [ -z "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    dirty=false
  else
    dirty=true
  fi
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$head" "$dirty"
}

metric() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -1; }

row_rc=0
check_eq() { # <label> <actual> <expected>
  if [ "$2" = "$3" ]; then
    printf 'ASSERT %s=%s OK\n' "$1" "$2"
  else
    printf 'ASSERT %s=%s FAIL(expected=%s)\n' "$1" "${2:-<missing>}" "$3"
    row_rc=1
  fi
}
check_ge() { # <label> <actual> <min>
  if [ -n "$2" ] && [ "$2" -ge "$3" ] 2>/dev/null; then
    printf 'ASSERT %s=%s OK(min=%s)\n' "$1" "$2" "$3"
  else
    printf 'ASSERT %s=%s FAIL(min=%s)\n' "$1" "${2:-<missing>}" "$3"
    row_rc=1
  fi
}

run_heavy() { # <cmd...>
  if [ -x "$HEAVY" ]; then
    "$HEAVY" --timeout 1800 -- "$@"
  else
    "$@"
  fi
}

site_line() { # <file> <pattern>
  grep -nF -- "$2" "$1" | head -1 | cut -d: -f1
}

run_r1() {
  printf '## R1 4 个盲区站点归零\n'
  local login_cn sync_cn upload_cn sites ascii_left err_echo log_kept
  local l1 l2 l3 l4
  login_cn="$(grep -cF '请先登录后再操作' "$UA" || true)"
  sync_cn="$(grep -cF '用户信息同步失败，请稍后重试' "$UA" || true)"
  upload_cn="$(grep -cF '"照片已上传"' "$UO" || true)"
  sites=$((login_cn + sync_cn + upload_cn))
  # 只统计本单 4 个站点（同文件里 #2798 范围的其余字面量不在本单口径内）
  ascii_left=$(( $(grep -c 'login required' "$UA" || true) \
    + $(grep -c 'user sync failed: ' "$UA" || true) \
    + $(grep -c 'msg := "upload success"' "$UO" || true) ))
  err_echo="$(awk '/user sync failed: " *\+ *err\.Error\(\)/ {c++} END {print c+0}' "$UA")"
  log_kept="$(grep -cF 'EnsureLocalUser failed' "$UA" || true)"

  l1="$(site_line "$UA" '请先登录后再操作')"
  l2="$(grep -nF '请先登录后再操作' "$UA" | sed -n '2p' | cut -d: -f1)"
  l3="$(site_line "$UA" '用户信息同步失败，请稍后重试')"
  l4="$(site_line "$UO" '"照片已上传"')"

  printf 'SITE_1=%s:%s -> 请先登录后再操作\n' "$UA" "${l1:-MISSING}"
  printf 'SITE_2=%s:%s -> 请先登录后再操作\n' "$UA" "${l2:-MISSING}"
  printf 'SITE_3=%s:%s -> 用户信息同步失败，请稍后重试\n' "$UA" "${l3:-MISSING}"
  printf 'SITE_4=%s:%s -> 照片已上传\n' "$UO" "${l4:-MISSING}"
  printf 'SITES=%s\n' "$sites"
  printf 'ASCII_LEFT=%s\n' "$ascii_left"
  printf 'ERR_ECHO_LEFT=%s\n' "$err_echo"
  printf 'LOG_KEPT=%s\n' "$log_kept"

  check_eq SITES "$sites" 4
  check_eq ASCII_LEFT "$ascii_left" 0
  check_eq ERR_ECHO_LEFT "$err_echo" 0
  check_ge LOG_KEPT "$log_kept" 1
  # 4 个站点行号必须全部定位到（缺一即 FAIL）
  for v in "$l1" "$l2" "$l3" "$l4"; do
    if [ -z "$v" ]; then
      printf 'ASSERT SITE_LINE_MISSING=1 FAIL(expected=0)\n'
      row_rc=1
    fi
  done
}

run_r2() {
  printf '## R2 地址/证件照用例回归（码/状态不变）\n'
  local log rc pass fail run
  log="$ROOT/tmp/r2-tests-2896.log"
  ( cd backend && run_heavy go test ./handlers -run "$NAMED_TESTS" -count=1 -v ) > "$log" 2>&1
  rc=$?
  pass="$(grep -c '^--- PASS:' "$log" || true)"
  fail="$(grep -c '^--- FAIL:' "$log" || true)"
  run=$((pass + fail))
  printf 'TESTS_RUN=%s\n' "$run"
  printf 'TESTS_PASS=%s\n' "$pass"
  printf 'TESTS_FAIL=%s\n' "$fail"
  printf 'GO_TEST_EXIT=%s\n' "$rc"
  printf '%s\n' "$(grep '^--- PASS:' "$log" || true)"
  if [ "$rc" != "0" ]; then
    printf 'TEST_TAIL=%s\n' "$(tail -n 5 "$log" | tr '\n' ' ')"
  fi
  check_ge TESTS_RUN "$run" 5
  check_ge TESTS_PASS "$pass" 5
  check_eq TESTS_FAIL "$fail" 0
  check_eq GO_TEST_EXIT "$rc" 0
}

run_r3() {
  printf '## R3 构建/编译\n'
  local build_rc smoke_rc
  ( cd backend && run_heavy go build ./... ) > "$ROOT/tmp/r3-build-2896.log" 2>&1
  build_rc=$?
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$ROOT/tmp/r3-smoke-2896.log" 2>&1
  smoke_rc=$?
  printf 'BUILD_EXIT=%s\n' "$build_rc"
  printf 'COMPILE_SMOKE_EXIT=%s\n' "$smoke_rc"
  if [ "$build_rc" != "0" ]; then
    printf 'BUILD_TAIL=%s\n' "$(tail -n 3 "$ROOT/tmp/r3-build-2896.log" | tr '\n' ' ')"
  fi
  if [ "$smoke_rc" != "0" ]; then
    printf 'SMOKE_TAIL=%s\n' "$(tail -n 3 "$ROOT/tmp/r3-smoke-2896.log" | tr '\n' ' ')"
  fi
  check_eq BUILD_EXIT "$build_rc" 0
  check_eq COMPILE_SMOKE_EXIT "$smoke_rc" 0
}

run_r4() {
  printf '## R4 ASCII 类级闸不回归\n'
  local out rc new new_expr
  out="$(bash "$SCAN" --check 2>&1)"; rc=$?
  new="$(metric "$out" NEW)"
  new_expr="$(metric "$out" NEW_EXPR)"
  printf 'NEW=%s\n' "${new:-<missing>}"
  printf 'NEW_EXPR=%s\n' "${new_expr:-<missing>}"
  printf 'SCAN_EXIT=%s\n' "$rc"
  check_eq NEW "$new" 0
  check_eq NEW_EXPR "$new_expr" 0
  check_eq SCAN_EXIT "$rc" 0
}

if [ "$#" -eq 0 ]; then
  usage
  exit 2
fi
for row in "$@"; do
  case "$row" in
    r1|r2|r3|r4) ;;
    *) echo "unknown row: $row" >&2; usage; exit 2 ;;
  esac
done

overall=0
provenance
for row in "$@"; do
  row_rc=0
  printf '\n'
  "run_$row"
  if [ "$row_rc" = "0" ]; then
    printf 'RESULT: PASS\n'
  else
    printf 'RESULT: FAIL\n'
    overall=1
  fi
done
exit "$overall"
