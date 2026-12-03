#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2887.sh — #2887 表达式闸取值放宽证据执行器。
#
# 用法：
#   bash scripts/verify-2887.sh r1   # 取值/风险判定脏净夹具（9 夹具，含逗号在字符串内、纯 %d、中文业务对象）
#   bash scripts/verify-2887.sh r2   # 修前快照必红（现存 3 处被新口径抓到）
#   bash scripts/verify-2887.sh r3   # 修后必绿（闸绿 + 构建绿 + 定向测试绿 + 文案已中文 + --update-baseline 解析失败不写盘）
#   bash scripts/verify-2887.sh r4   # 注入回归：新闸判红、旧闸漏判（红绿实证）
#   bash scripts/verify-2887.sh r1 r2 r3 r4
#
# 每个子命令只跑本行证据、断言 token，末行 `RESULT: PASS|FAIL`，exit 0/1。
#
# provenance 首行：`# build=1.0.<fix-short> # commit=<40 位 sha> # dirty=false`
#   dirty 只统计**已跟踪文件**改动（`git status --porcelain --untracked-files=no`）：
#   证据文件在生成时必然刚创建，不得因此把证据判成脏树。
#
# 临时目录默认落在仓库 tmp/（本机 /tmp 为小容量 tmpfs，Go 构建工作目录会撑爆）。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2
export TMPDIR="${TMPDIR:-$ROOT/tmp}"
mkdir -p "$TMPDIR"

SCAN="$ROOT/scripts/scan-ascii-messages.sh"
HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
LEAK_FILES=(
  backend/handlers/site_member_common.go
  backend/handlers/merchant_member.go
  backend/handlers/report.go
)

usage() { sed -n '2,20p' "${BASH_SOURCE[0]}"; }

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

run_heavy() { # <cmd...>
  if [ -x "$HEAVY" ]; then
    "$HEAVY" --timeout 1800 -- "$@"
  else
    "$@"
  fi
}

git_commit_removing() { # <needle> <path>
  git log -1 --format=%H -S "$1" -- "$2" 2>/dev/null || true
}

run_r1() {
  printf '## R1 取值与风险判定脏净夹具（9 夹具）\n'
  local out rc
  out="$(bash "$SCAN" --self-test 2>&1)"; rc=$?
  printf '%s\n' "$out" | grep -E '^SELF_TEST_'
  printf 'SELFTEST_EXIT=%d\n' "$rc"
  check_eq SELF_TEST_DETECTED "$(metric "$out" SELF_TEST_DETECTED)" 1
  check_eq SELF_TEST_CLEAN "$(metric "$out" SELF_TEST_CLEAN)" 0
  check_eq SELF_TEST_EXPR_DETECTED "$(metric "$out" SELF_TEST_EXPR_DETECTED)" 1
  check_eq SELF_TEST_EXPR_CLEAN "$(metric "$out" SELF_TEST_EXPR_CLEAN)" 0
  check_eq SELF_TEST_EXPR_SPRINTF_RED "$(metric "$out" SELF_TEST_EXPR_SPRINTF_RED)" 1
  check_eq SELF_TEST_EXPR_ERR_ARG_RED "$(metric "$out" SELF_TEST_EXPR_ERR_ARG_RED)" 1
  check_eq SELF_TEST_EXPR_COMMA_IN_STRING_RED "$(metric "$out" SELF_TEST_EXPR_COMMA_IN_STRING_RED)" 1
  check_eq SELF_TEST_EXPR_FMT_CLEAN "$(metric "$out" SELF_TEST_EXPR_FMT_CLEAN)" 0
  check_eq SELF_TEST_EXPR_TYPEDMSG_CLEAN "$(metric "$out" SELF_TEST_EXPR_TYPEDMSG_CLEAN)" 0
  check_eq SELF_TEST_EXPR_PARSE_ERROR_RED "$(metric "$out" SELF_TEST_EXPR_PARSE_ERROR_RED)" 1
  check_eq SELFTEST_EXIT "$rc" 0
}

build_prefix_snapshot() { # <fixture-dir>
  # 「修前快照」= 当前树 + 3 个泄漏文件替换为「移除旧文案的提交」的父提交版本。
  # 用 -S 反查提交（不硬编码 issue 号/commit）：该提交就是移除旧文案的那一次，
  # 其父提交即修前内容。
  local fixture="$1" f sha needle parent
  mkdir -p "$fixture/backend"
  cp -R "$ROOT/backend/handlers" "$fixture/backend/handlers"
  cp -R "$ROOT/backend/middleware" "$fixture/backend/middleware"
  for f in "${LEAK_FILES[@]}"; do
    case "$f" in
      *report.go) needle='Failed to generate report' ;;
      *) needle='Failed to add member' ;;
    esac
    sha="$(git_commit_removing "$needle" "$f")"
    if [ -z "$sha" ]; then
      printf 'SNAPSHOT_ERROR=removal-commit-not-found:%s\n' "$f"
      return 1
    fi
    parent="$(git rev-parse "${sha}^" 2>/dev/null || true)"
    if [ -z "$parent" ]; then
      printf 'SNAPSHOT_ERROR=parent-missing:%s\n' "$f"
      return 1
    fi
    if ! git show "${parent}:${f}" > "$fixture/$f" 2>/dev/null; then
      printf 'SNAPSHOT_ERROR=show-failed:%s:%s\n' "$f" "$parent"
      return 1
    fi
    printf 'SNAPSHOT_FILE=%s <- %s\n' "$f" "${parent:0:9}"
  done
}

run_r2() {
  printf '## R2 修前快照必红（现存 3 处被新口径抓到）\n'
  local fixture out rc total keys rows new_expr parse_err decisive
  fixture="$(mktemp -d "$ROOT/tmp/prefix-2887.XXXXXX")"
  if ! build_prefix_snapshot "$fixture"; then
    rm -rf "$fixture"; row_rc=1; return
  fi
  out="$(ASCII_SCAN_ROOT="$fixture" bash "$SCAN" --check 2>&1)"; rc=$?
  total="$(metric "$out" EXPR_TOTAL)"
  keys="$(metric "$out" EXPR_KEYS)"
  rows="$(metric "$out" EXPR_BASELINE_ROWS)"
  new_expr="$(metric "$out" NEW_EXPR)"
  parse_err="$(metric "$out" PARSE_ERROR)"
  decisive=0
  [ "$new_expr" = "3" ] && [ "$rc" = "1" ] && [ "$parse_err" = "0" ] && decisive=1
  printf 'EXPR_TOTAL=%s\n' "${total:-<missing>}"
  printf 'EXPR_KEYS=%s\n' "${keys:-<missing>}"
  printf 'EXPR_BASELINE_ROWS=%s\n' "${rows:-<missing>}"
  printf 'NEW_EXPR=%s\n' "${new_expr:-<missing>}"
  printf 'CHECK_EXIT=%s\n' "$rc"
  printf 'PARSE_ERROR=%s\n' "${parse_err:-<missing>}"
  printf 'PREFIX_RED_DECISIVE=%d\n' "$decisive"
  printf '%s\n' "$out" | grep '^NEW_EXPR: ' || true
  rm -rf "$fixture"
  check_eq EXPR_TOTAL "$total" 52
  check_eq EXPR_KEYS "$keys" 28
  check_eq EXPR_BASELINE_ROWS "$rows" 25
  check_eq NEW_EXPR "$new_expr" 3
  check_eq CHECK_EXIT "$rc" 1
  check_eq PARSE_ERROR "$parse_err" 0
  check_eq PREFIX_RED_DECISIVE "$decisive" 1
}

run_r3() {
  printf '## R3 修后必绿（闸绿、构建绿、定向测试绿、文案已中文、--update-baseline 解析失败不写盘）\n'
  local out rc total keys rows new_expr new_ascii old_hits new_hits build_rc test_rc
  out="$(bash "$SCAN" --check 2>&1)"; rc=$?
  total="$(metric "$out" EXPR_TOTAL)"
  keys="$(metric "$out" EXPR_KEYS)"
  rows="$(metric "$out" EXPR_BASELINE_ROWS)"
  new_expr="$(metric "$out" NEW_EXPR)"
  new_ascii="$(metric "$out" NEW_ASCII)"
  old_hits="$(grep -h -E 'Failed to add member|Failed to generate report' "${LEAK_FILES[@]}" 2>/dev/null | wc -l | tr -d ' ')"
  new_hits="$(
    { grep -h -F '添加成员失败，请稍后重试' backend/handlers/site_member_common.go backend/handlers/merchant_member.go 2>/dev/null
      grep -h -F '生成报告失败，请稍后重试' backend/handlers/report.go 2>/dev/null
    } | wc -l | tr -d ' ')"
  ( cd backend && run_heavy go build ./... ) > "$ROOT/tmp/r3-build.log" 2>&1
  build_rc=$?
  ( cd backend && run_heavy go test ./handlers -run 'TestAddMember|TestAddMerchantMember' -count=1 ) > "$ROOT/tmp/r3-test.log" 2>&1
  test_rc=$?
  printf 'EXPR_TOTAL=%s\n' "${total:-<missing>}"
  printf 'EXPR_KEYS=%s\n' "${keys:-<missing>}"
  printf 'EXPR_BASELINE_ROWS=%s\n' "${rows:-<missing>}"
  printf 'NEW_EXPR=%s\n' "${new_expr:-<missing>}"
  printf 'NEW_ASCII=%s\n' "${new_ascii:-<missing>}"
  printf 'OLD_TEXT_HITS=%s\n' "$old_hits"
  printf 'NEW_TEXT_HITS=%s\n' "$new_hits"
  printf 'BUILD_EXIT=%s\n' "$build_rc"
  printf 'TEST_EXIT=%s\n' "$test_rc"
  printf 'CHECK_EXIT=%s\n' "$rc"
  if [ "$build_rc" != "0" ]; then printf 'BUILD_TAIL=%s\n' "$(tail -n 3 "$ROOT/tmp/r3-build.log" 2>/dev/null | tr '\n' ' ')"; fi
  if [ "$test_rc" != "0" ]; then printf 'TEST_TAIL=%s\n' "$(tail -n 3 "$ROOT/tmp/r3-test.log" 2>/dev/null | tr '\n' ' ')"; fi
  check_eq EXPR_TOTAL "$total" 49
  check_eq EXPR_KEYS "$keys" 25
  check_eq EXPR_BASELINE_ROWS "$rows" 25
  check_eq NEW_EXPR "$new_expr" 0
  check_eq NEW_ASCII "$new_ascii" 0
  check_eq OLD_TEXT_HITS "$old_hits" 0
  check_eq NEW_TEXT_HITS "$new_hits" 3
  check_eq BUILD_EXIT "$build_rc" 0
  check_eq TEST_EXIT "$test_rc" 0
  check_eq CHECK_EXIT "$rc" 0
  # review Bug 1：--update-baseline 解析失败必须先判红且不写盘（同一 R3 产物内）
  run_update_baseline_guard
}

# #2887 F1（review Bug 1）：--update-baseline 在取值解析失败时必须先判红、不写盘。
# 用隔离扫描根 + 隔离基线副本，断言 exit 2、PARSE_ERROR>0、两份基线 sha256 不变。
run_update_baseline_guard() {
  printf '\n## R3b --update-baseline 解析失败不写盘（review Bug 1）\n'
  local fixture scan_root base_dir ub_out ub_rc sha_before_base sha_after_base sha_before_expr sha_after_expr
  local unchanged_base=0 unchanged_expr=0 parsed
  fixture="$(mktemp -d "$ROOT/tmp/ubguard-2887.XXXXXX")"
  scan_root="$fixture/scan"
  base_dir="$fixture/base"
  mkdir -p "$scan_root/backend/handlers" "$base_dir"
  cat > "$scan_root/backend/handlers/zz_broken_2887.go" <<'GO'
package handlers

var brokenProbe = gin.H{"code": 50000, "message": fmt.Sprintf("x", err
GO
  cp docs/ops/ascii-message-baseline.txt "$base_dir/ascii-message-baseline.txt"
  cp docs/ops/ascii-message-expr-baseline.txt "$base_dir/ascii-message-expr-baseline.txt"
  sha_before_base="$(sha256sum "$base_dir/ascii-message-baseline.txt" | cut -d' ' -f1)"
  sha_before_expr="$(sha256sum "$base_dir/ascii-message-expr-baseline.txt" | cut -d' ' -f1)"
  ub_out="$(ASCII_SCAN_ROOT="$scan_root" \
            ASCII_BASELINE="$base_dir/ascii-message-baseline.txt" \
            ASCII_EXPR_BASELINE="$base_dir/ascii-message-expr-baseline.txt" \
            bash "$SCAN" --update-baseline 2>&1)"; ub_rc=$?
  sha_after_base="$(sha256sum "$base_dir/ascii-message-baseline.txt" | cut -d' ' -f1)"
  sha_after_expr="$(sha256sum "$base_dir/ascii-message-expr-baseline.txt" | cut -d' ' -f1)"
  [ "$sha_before_base" = "$sha_after_base" ] && unchanged_base=1
  [ "$sha_before_expr" = "$sha_after_expr" ] && unchanged_expr=1
  parsed="$(metric "$ub_out" PARSE_ERROR)"
  printf 'UPDATE_PARSE_EXIT=%s\n' "$ub_rc"
  printf 'UPDATE_PARSE_ERROR=%s\n' "${parsed:-<missing>}"
  printf 'UPDATE_BASELINE_SHA_UNCHANGED=%d\n' "$unchanged_base"
  printf 'UPDATE_EXPR_BASELINE_SHA_UNCHANGED=%d\n' "$unchanged_expr"
  printf '%s\n' "$ub_out" | grep '^PARSE_ERROR: ' || true
  rm -rf "$fixture"
  check_eq UPDATE_PARSE_EXIT "$ub_rc" 2
  check_eq UPDATE_PARSE_ERROR "$parsed" 1
  check_eq UPDATE_BASELINE_SHA_UNCHANGED "$unchanged_base" 1
  check_eq UPDATE_EXPR_BASELINE_SHA_UNCHANGED "$unchanged_expr" 1
}

run_r4() {
  printf '## R4 注入回归：新闸判红、旧闸漏判（红绿实证）\n'
  local fixture inj_file old_scan out rc inj_new inj_exit old_out old_rc old_miss decisive
  fixture="$(mktemp -d "$ROOT/tmp/inject-2887.XXXXXX")"
  mkdir -p "$fixture/backend"
  cp -R "$ROOT/backend/handlers" "$fixture/backend/handlers"
  cp -R "$ROOT/backend/middleware" "$fixture/backend/middleware"
  inj_file="$fixture/backend/handlers/zz_inject_2887.go"
  cat > "$inj_file" <<'GO'
package handlers

var injectProbe = gin.H{"code": 50000, "message": fmt.Sprintf("boom %v", err)}
GO

  # 新闸：注入形态必须判红（NEW_EXPR=1 且 exit 1）
  out="$(ASCII_SCAN_ROOT="$fixture" bash "$SCAN" --check 2>&1)"; rc=$?
  inj_new="$(metric "$out" NEW_EXPR)"
  inj_exit="$rc"

  # 旧闸（修前脚本，取自「移除 EXPR_PATTERN 的提交」的父提交）：同注入必须漏判
  local sha parent
  sha="$(git_commit_removing 'EXPR_PATTERN' scripts/scan-ascii-messages.sh)"
  old_scan="$ROOT/tmp/old-scan-ascii-2887.sh"
  if [ -z "$sha" ]; then
    printf 'INJECT_ERROR=old-gate-commit-not-found\n'
    rm -rf "$fixture"; row_rc=1; return
  fi
  parent="$(git rev-parse "${sha}^" 2>/dev/null || true)"
  if ! git show "${parent}:scripts/scan-ascii-messages.sh" > "$old_scan" 2>/dev/null; then
    printf 'INJECT_ERROR=old-gate-show-failed\n'
    rm -rf "$fixture"; row_rc=1; return
  fi
  printf 'OLD_GATE_COMMIT=%s\n' "${parent:0:9}"
  old_out="$(ASCII_SCAN_ROOT="$fixture" bash "$old_scan" --check 2>&1)"; old_rc=$?
  old_miss=0
  [ "$(metric "$old_out" NEW_EXPR)" = "0" ] && [ "$old_rc" = "0" ] && old_miss=1

  decisive=0
  [ "$inj_new" = "1" ] && [ "$inj_exit" = "1" ] && [ "$old_miss" = "1" ] && decisive=1
  printf 'INJECT_NEW_EXPR=%s\n' "${inj_new:-<missing>}"
  printf 'INJECT_EXIT=%s\n' "$inj_exit"
  printf 'OLD_GATE_NEW_EXPR=%s\n' "$(metric "$old_out" NEW_EXPR)"
  printf 'OLD_GATE_MISS=%d\n' "$old_miss"
  printf 'OLD_GATE_EXIT=%s\n' "$old_rc"
  printf 'DECISIVE=%d\n' "$decisive"
  rm -rf "$fixture"
  check_eq INJECT_NEW_EXPR "$inj_new" 1
  check_eq INJECT_EXIT "$inj_exit" 1
  check_eq OLD_GATE_MISS "$old_miss" 1
  check_eq OLD_GATE_EXIT "$old_rc" 0
  check_eq DECISIVE "$decisive" 1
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
