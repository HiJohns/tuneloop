#!/usr/bin/env bash
# verify-2877.sh — #2877 S1 证据执行器。
#
# 用法：
#   bash scripts/verify-2877.sh r1   # 夹具级红绿（8 夹具，含伪附回归）
#   bash scripts/verify-2877.sh r2   # 真实仓库基线：指标、恒等式与基线文件一致
#   bash scripts/verify-2877.sh r3   # 出口锚点漂移必须判红（负例）
#   bash scripts/verify-2877.sh r4   # 基线锚点漂移必须判红（负例）+ 真实仓库零漂移
#   bash scripts/verify-2877.sh r1 r2 r3 r4 r5
#
# 每个子命令只跑本行证据、断言 token，末行 `RESULT: PASS|FAIL`，exit 0/1。
# 产物写入 docs/evidence/2877/R<N>-*.txt（仓库可见，不落 tmp/ 作为唯一证据）。
#
# provenance 首行：`# build=1.0.<fix-short> # commit=<40 位 sha> # dirty=false`
#   dirty 只统计**已跟踪文件**的改动（`git status --porcelain --untracked-files=no`）：
#   证据文件本身在生成时必然处于「未跟踪/刚创建」状态，不得因此把证据判成脏树。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

SCAN="$ROOT/scripts/scan-bind-code.sh"
ANCHORS="$ROOT/docs/ops/bind-exit-anchors.txt"
BASELINE="$ROOT/docs/ops/bind-handwritten-baseline.txt"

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

metric() { # <text> <token>
  printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -1
}

row_rc=0
check_eq() { # <label> <actual> <expected>
  if [ "$2" = "$3" ]; then
    printf 'ASSERT %s=%s OK\n' "$1" "$2"
  else
    printf 'ASSERT %s=%s FAIL(expected=%s)\n' "$1" "${2:-<missing>}" "$3"
    row_rc=1
  fi
}

rename_func_in_file() { # <file> <func>
  python3 - "$1" "$2" <<'PY'
import re, sys
path, fn = sys.argv[1], sys.argv[2]
text = open(path).read()
new_text, n = re.subn(
    r'(\nfunc\s+(?:\([^)]*\)\s*)?)' + re.escape(fn) + r'\s*\(',
    lambda m: m.group(1) + fn + 'DriftFixture(',
    text, count=1)
if n != 1:
    sys.exit(3)
open(path, 'w').write(new_text)
PY
}

run_r1() {
  printf '## R1 夹具级红绿（8 夹具，含伪附回归）\n'
  local out rc
  out="$(bash "$SCAN" --self-test 2>&1)"; rc=$?
  printf '%s\n' "$out" | grep -E '^SELF_TEST_'
  printf 'SELFTEST_EXIT=%d\n' "$rc"
  check_eq SELF_TEST_DETECTED "$(metric "$out" SELF_TEST_DETECTED)" 1
  check_eq SELF_TEST_CLEAN "$(metric "$out" SELF_TEST_CLEAN)" 0
  check_eq SELF_TEST_HANDWRITTEN_RED "$(metric "$out" SELF_TEST_HANDWRITTEN_RED)" 1
  check_eq SELF_TEST_MIXED_RED "$(metric "$out" SELF_TEST_MIXED_RED)" 1
  check_eq SELF_TEST_UNHANDLED_RED "$(metric "$out" SELF_TEST_UNHANDLED_RED)" 2
  check_eq SELF_TEST_FALSE_ATTACH "$(metric "$out" SELF_TEST_FALSE_ATTACH)" 0
  check_eq SELFTEST_EXIT "$rc" 0
}

run_r2() {
  printf '## R2 真实仓库基线：指标、恒等式与基线文件一致\n'
  local out rc
  out="$(bash "$SCAN" --report 2>&1)"; rc=$?
  local tokens="TOTAL_BIND_SITES BIND_SITES CODE_40002 VIOLATION_EXIT HANDWRITTEN_BIND_SITES HANDWRITTEN_OK HANDWRITTEN_MIXED HANDWRITTEN_PURE HANDWRITTEN_UNHANDLED HANDWRITTEN_ALLOWLISTED HANDWRITTEN_VIOLATION VIOLATION UNRESOLVED ANCHOR_MISS BASELINE_MISS BASELINE_DIFF HANDWRITTEN_NEW"
  local t
  for t in $tokens; do
    printf '%s=%s\n' "$t" "$(metric "$out" "$t")"
  done
  printf 'REPORT_EXIT=%d\n' "$rc"
  check_eq TOTAL_BIND_SITES "$(metric "$out" TOTAL_BIND_SITES)" 181
  check_eq HANDWRITTEN_BIND_SITES "$(metric "$out" HANDWRITTEN_BIND_SITES)" 88
  check_eq HANDWRITTEN_MIXED "$(metric "$out" HANDWRITTEN_MIXED)" 23
  check_eq HANDWRITTEN_PURE "$(metric "$out" HANDWRITTEN_PURE)" 57
  check_eq HANDWRITTEN_UNHANDLED "$(metric "$out" HANDWRITTEN_UNHANDLED)" 8
  check_eq HANDWRITTEN_ALLOWLISTED "$(metric "$out" HANDWRITTEN_ALLOWLISTED)" 0
  check_eq HANDWRITTEN_OK "$(metric "$out" HANDWRITTEN_OK)" 0
  check_eq HANDWRITTEN_VIOLATION "$(metric "$out" HANDWRITTEN_VIOLATION)" 88
  check_eq VIOLATION "$(metric "$out" VIOLATION)" 88
  check_eq UNRESOLVED "$(metric "$out" UNRESOLVED)" 0
  check_eq BASELINE_DIFF "$(metric "$out" BASELINE_DIFF)" 0
  check_eq REPORT_EXIT "$rc" 0
}

make_drift_fixture() { # <outdir> <file-under-handlers> <func>
  # 整目录复制：漂移夹具必须只让「被改名的那个锚点」失配（MISS=1），
  # 否则缺文件会同时制造 92 条虚假 miss，无法证明漂移检测本身。
  local outdir="$1" file="$2" fn="$3"
  mkdir -p "$outdir/backend"
  cp -R "$ROOT/backend/handlers" "$outdir/backend/handlers"
  if ! rename_func_in_file "$outdir/backend/handlers/$file" "$fn"; then
    printf 'FIXTURE_ERROR=rename-failed:%s:%s\n' "$file" "$fn"
    return 1
  fi
  printf 'FIXTURE=renamed %s:%s -> %sDriftFixture\n' "$file" "$fn" "$fn"
}

run_r3() {
  printf '## R3 出口锚点漂移必须判红（负例）\n'
  local anchor file fn fixture out rc miss exit_miss drift
  anchor="$(grep -v '^#' "$ANCHORS" | grep -v '^[[:space:]]*$' | head -1 | awk '{print $1}')"
  file="${anchor%%:*}"; fn="${anchor##*:}"
  if [ -z "$anchor" ] || [ "$file" = "$anchor" ]; then
    printf 'FIXTURE_ERROR=anchor-file-empty-or-malformed\n'; row_rc=1; return
  fi
  fixture="$(mktemp -d "$ROOT/tmp/drift-anchor.XXXXXX")"
  make_drift_fixture "$fixture" "$file" "$fn" || { rm -rf "$fixture"; row_rc=1; return; }
  out="$(BIND_SCAN_ROOT="$fixture" \
         BIND_ANCHORS_FILE="$ANCHORS" \
         BIND_BASELINE_FILE="$fixture/no-baseline.txt" \
         BIND_BASELINE_BOOTSTRAP=0 \
         bash "$SCAN" --check 2>&1)"; rc=$?
  miss="$(metric "$out" ANCHOR_MISS)"
  exit_miss="$rc"
  drift=0
  [ "$miss" = "1" ] && [ "$exit_miss" = "1" ] && drift=1
  printf 'DRIFT_FIXTURE_ANCHOR_MISS=%s\n' "${miss:-<missing>}"
  printf 'DRIFT_FIXTURE_EXIT=%s\n' "$exit_miss"
  printf 'ANCHOR_DRIFT_DETECTED=%d\n' "$drift"
  rm -rf "$fixture"
  check_eq DRIFT_FIXTURE_ANCHOR_MISS "$miss" 1
  check_eq DRIFT_FIXTURE_EXIT "$exit_miss" 1
  check_eq ANCHOR_DRIFT_DETECTED "$drift" 1
}

run_r4() {
  printf '## R4 基线锚点漂移必须判红（负例）+ 真实仓库零漂移\n'
  local anchor file fn fixture out rc miss exit_miss drift real
  anchor="$(grep -v '^#' "$BASELINE" | grep -v '^[[:space:]]*$' | head -1 | cut -f1)"
  file="${anchor%%:*}"; fn="${anchor##*:}"
  if [ -z "$anchor" ] || [ "$file" = "$anchor" ]; then
    printf 'FIXTURE_ERROR=baseline-empty-or-malformed\n'; row_rc=1; return
  fi
  fixture="$(mktemp -d "$ROOT/tmp/drift-baseline.XXXXXX")"
  make_drift_fixture "$fixture" "$file" "$fn" || { rm -rf "$fixture"; row_rc=1; return; }
  out="$(BIND_SCAN_ROOT="$fixture" \
         BIND_ANCHORS_FILE="$ANCHORS" \
         BIND_BASELINE_FILE="$BASELINE" \
         BIND_BASELINE_BOOTSTRAP=0 \
         bash "$SCAN" --check 2>&1)"; rc=$?
  miss="$(metric "$out" BASELINE_MISS)"
  exit_miss="$rc"
  drift=0
  [ "$miss" = "1" ] && [ "$exit_miss" = "1" ] && drift=1
  printf 'BASELINE_DRIFT_FIXTURE_MISS=%s\n' "${miss:-<missing>}"
  printf 'BASELINE_DRIFT_FIXTURE_EXIT=%s\n' "$exit_miss"
  printf 'BASELINE_DRIFT_DETECTED=%d\n' "$drift"
  rm -rf "$fixture"

  real="$(bash "$SCAN" --report 2>&1)"
  printf 'ANCHOR_COVERED=%s\n' "$(metric "$real" ANCHOR_COVERED)"
  printf 'ANCHOR_MISS=%s\n' "$(metric "$real" ANCHOR_MISS)"
  printf 'BASELINE_MISS=%s\n' "$(metric "$real" BASELINE_MISS)"
  printf 'HANDWRITTEN_NEW=%s\n' "$(metric "$real" HANDWRITTEN_NEW)"

  check_eq BASELINE_DRIFT_FIXTURE_MISS "$miss" 1
  check_eq BASELINE_DRIFT_FIXTURE_EXIT "$exit_miss" 1
  check_eq ANCHOR_COVERED "$(metric "$real" ANCHOR_COVERED)" 93
  check_eq ANCHOR_MISS "$(metric "$real" ANCHOR_MISS)" 0
  check_eq BASELINE_MISS "$(metric "$real" BASELINE_MISS)" 0
  check_eq HANDWRITTEN_NEW "$(metric "$real" HANDWRITTEN_NEW)" 0
}

run_r5() {
  printf '## R5 真实仓库 --check 的红必须是真实违规\n'
  local out rc
  out="$(bash "$SCAN" --check 2>&1)"; rc=$?
  printf 'SCAN_EXIT=%s\n' "$rc"
  printf 'VIOLATION=%s\n' "$(metric "$out" VIOLATION)"
  printf 'VIOLATION_EXIT=%s\n' "$(metric "$out" VIOLATION_EXIT)"
  printf 'UNRESOLVED=%s\n' "$(metric "$out" UNRESOLVED)"
  printf 'ANCHOR_MISS=%s\n' "$(metric "$out" ANCHOR_MISS)"
  printf 'BASELINE_MISS=%s\n' "$(metric "$out" BASELINE_MISS)"
  printf 'KNOWN_VIOLATION=%s\n' "$(metric "$out" KNOWN_VIOLATION)"
  check_eq SCAN_EXIT "$rc" 1
  check_eq VIOLATION "$(metric "$out" VIOLATION)" 88
  check_eq VIOLATION_EXIT "$(metric "$out" VIOLATION_EXIT)" 1
  check_eq UNRESOLVED "$(metric "$out" UNRESOLVED)" 0
  check_eq ANCHOR_MISS "$(metric "$out" ANCHOR_MISS)" 0
  check_eq BASELINE_MISS "$(metric "$out" BASELINE_MISS)" 0
  check_eq KNOWN_VIOLATION "$(metric "$out" KNOWN_VIOLATION)" INSTRUMENT_BATCH_IMPORT_445
}

if [ "$#" -eq 0 ]; then
  usage
  exit 2
fi

overall=0
for row in "$@"; do
  case "$row" in
    r1|r2|r3|r4|r5) ;;
    *) echo "unknown row: $row" >&2; usage; exit 2 ;;
  esac
done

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
