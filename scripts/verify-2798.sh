#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2798.sh — #2798 P2-2（用户自助/注册登录 英文 message 中文收口）证据执行器。
#
# 用法：
#   bash scripts/verify-2798.sh r1   # 文案收口：BEFORE/EXEMPT/AFTER 计数 + --check
#   bash scripts/verify-2798.sh r2   # 受影响用例回归（code/HTTP 不变）
#   bash scripts/verify-2798.sh r3   # 构建 + 编译冒烟
#   bash scripts/verify-2798.sh r4   # 基线只删 82 行不增 + 8 行豁免键保留 + 表达式基线不变
#   bash scripts/verify-2798.sh r1 r2 r3 r4
#
# 每个子命令只跑本行证据、断言 token，末行 `RESULT: PASS|FAIL`，exit 0/1。
# 首行 provenance：`# build=1.0.<fix-short> # commit=<40 位 sha> # dirty=false`
#   dirty 只统计**已跟踪文件**改动；证据文件生成时必然刚创建，不算脏。
#
# 「修前」口径：不硬编码 issue/commit，用 `git log -S <被删除的基线行>` 反查
# 「删除该基线行的提交」（即本单 fix 提交），其父提交版本即修前基线。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2
export TMPDIR="${TMPDIR:-$ROOT/tmp}"
mkdir -p "$TMPDIR"

SCAN="$ROOT/scripts/scan-ascii-messages.sh"
HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
BASELINE="docs/ops/ascii-message-baseline.txt"
EXPR_BASELINE="docs/ops/ascii-message-expr-baseline.txt"
BATCH=(
  user_address
  user_points
  referral
  user_onboarding
  wechat_bind
  registration_session
  auth
)
EXEMPT_KEYS=(
  'user not found'
  'invalid request body'
  'invalid side, must be front or back'
  'registration session expired, please resubmit'
  'registration session not found or not pending'
)
NAMED_TESTS='^(TestMigrateMergedAccountLocal_2445|TestPostRegister_NoPassword_WxBind_FullFlow|TestConfirmBind_MissingParams)$'

usage() { sed -n '2,17p' "${BASH_SOURCE[0]}"; }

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

batch_regex() { printf '^backend/handlers/(%s)[.]go\t' "$(IFS='|'; echo "${BATCH[*]}")"; }

# pre_fix_baseline <outfile> — 从「删除本批基线行的提交」的父提交取修前基线
pre_fix_baseline() { # <outfile> <baseline-path> <needle>
  local out="$1" path="$2" needle="$3" sha parent
  sha="$(git log -1 --format=%H -S "$needle" -- "$path" 2>/dev/null || true)"
  if [ -z "$sha" ]; then
    printf 'PREFIX_ERROR=commit-not-found:%s\n' "$needle"
    return 1
  fi
  parent="$(git rev-parse "${sha}^" 2>/dev/null || true)"
  if [ -z "$parent" ]; then
    printf 'PREFIX_ERROR=parent-missing:%s\n' "$sha"
    return 1
  fi
  printf 'PREFIX_COMMIT=%s\n' "${parent:0:9}"
  git show "${parent}:${path}" > "$out" 2>/dev/null || {
    printf 'PREFIX_ERROR=show-failed:%s:%s\n' "$parent" "$path"
    return 1
  }
}

prefix_parent() { # <needle> <path> -> 删除该行的提交的父提交（修前快照）
  local sha
  sha="$(git log -1 --format=%H -S "$1" -- "$2" 2>/dev/null || true)"
  if [ -z "$sha" ]; then
    return 1
  fi
  git rev-parse "${sha}^" 2>/dev/null || return 1
}

run_r1() {
  printf '## R1 文案收口（非豁免纯 ASCII 归零）\n'
  local pre after out rc
  local before_unique before_occ exempt_unique exempt_rows exempt_occ
  local after_unique after_occ non_exempt_unique non_exempt_occ

  pre="$(mktemp "$ROOT/tmp/base-before-2798.XXXXXX")"
  if ! pre_fix_baseline "$pre" "$BASELINE" 'failed to query addresses'; then
    rm -f "$pre"; row_rc=1; return
  fi

  before_unique="$(grep -cE "$(batch_regex)" "$pre" || true)"
  before_occ="$(grep -E "$(batch_regex)" "$pre" | awk -F'\t' '{s+=$3} END {print s+0}')"
  exempt_rows="$(grep -E "$(batch_regex)" "$pre" | awk -F'\t' -v keys="$(printf '%s\n' "${EXEMPT_KEYS[@]}")" 'BEGIN{n=split(keys,k,"\n");for(i=1;i<=n;i++) E[k[i]]=1} E[$2]{c++} END{print c+0}')"
  exempt_occ="$(grep -E "$(batch_regex)" "$pre" | awk -F'\t' -v keys="$(printf '%s\n' "${EXEMPT_KEYS[@]}")" 'BEGIN{n=split(keys,k,"\n");for(i=1;i<=n;i++) E[k[i]]=1} E[$2]{c+=$3} END{print c+0}')"
  exempt_unique="$(grep -E "$(batch_regex)" "$pre" | awk -F'\t' -v keys="$(printf '%s\n' "${EXEMPT_KEYS[@]}")" 'BEGIN{n=split(keys,k,"\n");for(i=1;i<=n;i++) E[k[i]]=1} E[$2]{print $2}' | sort -u | grep -c . || true)"
  rm -f "$pre"

  out="$(bash "$SCAN" --check 2>&1)"; rc=$?
  # 修后本批残留：直接扫当前代码（ASCII 且不含 CJK 的 message 行）
  local live
  live="$(mktemp "$ROOT/tmp/live-2798.XXXXXX")"
  grep -nE '"message": *"[^"]*"' $(printf 'backend/handlers/%s.go ' "${BATCH[@]}") \
    | grep -vP '[\x{4e00}-\x{9fff}]' > "$live" || true
  after_occ="$(grep -c . "$live" || true)"
  # (file,message) 行口径：user not found 在 4 个文件里是 4 行，不得合并成 1 条
  local rows
  rows="$(mktemp "$ROOT/tmp/live-rows-2798.XXXXXX")"
  sed -E 's|^([^:]+):[0-9]+:.*"message": *"([^"]*)".*|\1\t\2|' "$live" | sort -u > "$rows"
  after_unique="$(grep -c . "$rows" || true)"
  non_exempt_unique="$(EXEMPT_KEYS="$(printf '%s\n' "${EXEMPT_KEYS[@]}")" awk -F'\t' 'BEGIN{n=split(ENVIRON["EXEMPT_KEYS"],k,"\n");for(i=1;i<=n;i++) E[k[i]]=1} !($2 in E)' "$rows" | grep -c . || true)"
  non_exempt_occ="$(EXEMPT_KEYS="$(printf '%s\n' "${EXEMPT_KEYS[@]}")" awk -F'\t' 'BEGIN{n=split(ENVIRON["EXEMPT_KEYS"],k,"\n");for(i=1;i<=n;i++) E[k[i]]=1} !($2 in E){c++} END{print c+0}' "$rows")"
  rm -f "$live" "$rows"

  printf 'BATCH_FILES=%s\n' "${#BATCH[@]}"
  printf 'BEFORE_UNIQUE=%s\n' "$before_unique"
  printf 'BEFORE_OCC=%s\n' "$before_occ"
  printf 'EXEMPT_UNIQUE=%s\n' "$exempt_unique"
  printf 'EXEMPT_ROWS=%s\n' "$exempt_rows"
  printf 'EXEMPT_OCC=%s\n' "$exempt_occ"
  printf 'AFTER_UNIQUE=%s\n' "$after_unique"
  printf 'AFTER_OCC=%s\n' "$after_occ"
  printf 'AFTER_NON_EXEMPT_UNIQUE=%s\n' "$non_exempt_unique"
  printf 'AFTER_NON_EXEMPT_OCC=%s\n' "$non_exempt_occ"
  printf 'SCAN_EXIT=%s\n' "$rc"

  check_eq BATCH_FILES "${#BATCH[@]}" 7
  check_eq BEFORE_UNIQUE "$before_unique" 90
  check_eq BEFORE_OCC "$before_occ" 131
  check_eq EXEMPT_UNIQUE "$exempt_unique" 5
  check_eq EXEMPT_ROWS "$exempt_rows" 8
  check_eq AFTER_UNIQUE "$after_unique" 8
  check_eq AFTER_OCC "$after_occ" 19
  check_eq AFTER_NON_EXEMPT_UNIQUE "$non_exempt_unique" 0
  check_eq AFTER_NON_EXEMPT_OCC "$non_exempt_occ" 0
  check_eq SCAN_EXIT "$rc" 0
}

run_r2() {
  printf '## R2 受影响用例回归（码/状态不变）\n'
  local log rc pass fail run
  log="$ROOT/tmp/r2-tests-2798.log"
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
  check_ge TESTS_RUN "$run" 3
  check_ge TESTS_PASS "$pass" 3
  check_eq TESTS_FAIL "$fail" 0
  check_eq GO_TEST_EXIT "$rc" 0
}

run_r3() {
  printf '## R3 构建/编译\n'
  local build_rc smoke_rc
  ( cd backend && run_heavy go build ./... ) > "$ROOT/tmp/r3-build-2798.log" 2>&1
  build_rc=$?
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$ROOT/tmp/r3-smoke-2798.log" 2>&1
  smoke_rc=$?
  printf 'BUILD_EXIT=%s\n' "$build_rc"
  printf 'COMPILE_SMOKE_EXIT=%s\n' "$smoke_rc"
  if [ "$build_rc" != "0" ]; then
    printf 'BUILD_TAIL=%s\n' "$(tail -n 3 "$ROOT/tmp/r3-build-2798.log" | tr '\n' ' ')"
  fi
  if [ "$smoke_rc" != "0" ]; then
    printf 'SMOKE_TAIL=%s\n' "$(tail -n 3 "$ROOT/tmp/r3-smoke-2798.log" | tr '\n' ' ')"
  fi
  check_eq BUILD_EXIT "$build_rc" 0
  check_eq COMPILE_SMOKE_EXIT "$smoke_rc" 0
}

count_noncomment_rows() { grep -v '^#' "$1" | grep -c . || true; }

run_r4() {
  printf '## R4 基线只删 82 行不增 + 8 行豁免键保留\n'
  local pre added removed exempt_present expr_pre expr_diff
  pre="$(mktemp "$ROOT/tmp/base-before-r4-2798.XXXXXX")"
  if ! pre_fix_baseline "$pre" "$BASELINE" 'failed to query addresses'; then
    rm -f "$pre"; row_rc=1; return
  fi
  added="$(comm -13 <(grep -v '^#' "$pre" | sort) <(grep -v '^#' "$BASELINE" | sort) | grep -c . || true)"
  removed="$(comm -23 <(grep -v '^#' "$pre" | sort) <(grep -v '^#' "$BASELINE" | sort) | grep -c . || true)"
  exempt_present="$(grep -E "$(batch_regex)" "$BASELINE" | awk -F'\t' -v keys="$(printf '%s\n' "${EXEMPT_KEYS[@]}")" 'BEGIN{n=split(keys,k,"\n");for(i=1;i<=n;i++) E[k[i]]=1} E[$2]{c++} END{print c+0}')"
  expr_pre="$(mktemp "$ROOT/tmp/expr-before-2798.XXXXXX")"
  local parent
  if ! parent="$(prefix_parent 'failed to query addresses' "$BASELINE")" || [ -z "$parent" ]; then
    printf 'PREFIX_ERROR=parent-missing-for-expr-baseline\n'
    rm -f "$pre" "$expr_pre"; row_rc=1; return
  fi
  if ! git show "${parent}:${EXPR_BASELINE}" > "$expr_pre" 2>/dev/null; then
    printf 'PREFIX_ERROR=show-failed:%s:%s\n' "${parent:0:9}" "$EXPR_BASELINE"
    rm -f "$pre" "$expr_pre"; row_rc=1; return
  fi
  expr_diff="$(comm -3 <(grep -v '^#' "$expr_pre" | sort) <(grep -v '^#' "$EXPR_BASELINE" | sort) | grep -c . || true)"
  printf 'BASELINE_ADDED_ROWS=%s\n' "$added"
  printf 'BASELINE_REMOVED_ROWS=%s\n' "$removed"
  printf 'BASELINE_ROWS_AFTER=%s\n' "$(count_noncomment_rows "$BASELINE")"
  printf 'EXEMPT_ROWS_PRESENT=%s\n' "$exempt_present"
  printf 'EXPR_BASELINE_DIFF_ROWS=%s\n' "$expr_diff"
  rm -f "$pre" "$expr_pre"
  check_eq BASELINE_ADDED_ROWS "$added" 0
  check_eq BASELINE_REMOVED_ROWS "$removed" 82
  check_eq EXEMPT_ROWS_PRESENT "$exempt_present" 8
  check_eq EXPR_BASELINE_DIFF_ROWS "$expr_diff" 0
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
