#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2780.sh — Evidence Contract 执行器（#2780）。
#
# 用法：bash scripts/verify-2780.sh <r1|r2|r3> [...]
#
#   r1 → docs/evidence/2780/R1-redgreen.txt   `TestParseHeaderRow` 红绿：`<fix>^` 基线 FAIL
#        （english/chinese/mixed 三个子用例）→ HEAD PASS。
#   r2 → docs/evidence/2780/R2-legacy-guard.txt  已移除字段守卫子用例 + gofmt。
#   r3 → docs/evidence/2780/R3-build.txt        `go build ./...` + 全包编译冒烟。
#
# 每份产物首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# 其后为可 grep 的 TOKEN=VALUE 断言行（不打印裸全量 go test）。
#
# 环境（可覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_2780
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="f0073ae4773b0ff9a51f9fa512177f9a58cdc4f7"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2780
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-3]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: $0 <r1|r2|r3> [<row> ...]" >&2
      exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
RED_TREE="$(git rev-parse "${COMMIT}^" 2>/dev/null || true)"

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_2780}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2780}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild-$ISSUE}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$ISSUE" "$TMPDIR"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\n' >> "$artifact"
}

extract_tokens() {
  local log="$1"
  grep -E '[A-Z][A-Za-z0-9_]+=' "$log" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Eq "^$2=$3\$" "$1"
}

# R1：红绿 —— 修前基线（<fix>^）FAIL、HEAD PASS。
row_r1() {
  local artifact="$EDIR/R1-redgreen.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  local red_wt="$ROOT/tmp/wt-$ISSUE-red"
  local red_log="$ROOT/tmp/evidence-$ISSUE/r1-red.log"
  local green_log="$ROOT/tmp/evidence-$ISSUE/r1-green.log"
  header "$artifact"

  if [ -z "$RED_TREE" ]; then
    printf 'RED_TREE=\n' >> "$artifact"
    printf '# RESULT=FAIL\n' >> "$artifact"
    return 1
  fi

  git worktree remove --force "$red_wt" >/dev/null 2>&1 || true
  git worktree prune >/dev/null 2>&1 || true
  if ! git worktree add --detach "$red_wt" "$RED_TREE" > "$log" 2>&1; then
    printf 'RED_TREE=%s\n# RESULT=FAIL\n' "$RED_TREE" >> "$artifact"
    return 1
  fi
  ( cd "$red_wt/backend" && run_heavy go test ./service -run '^TestParseHeaderRow$' -count=1 -v ) > "$red_log" 2>&1
  local red_rc=$?
  ( cd "$ROOT/backend" && run_heavy go test ./service -run '^TestParseHeaderRow$' -count=1 -v ) > "$green_log" 2>&1
  local green_rc=$?
  git worktree remove --force "$red_wt" >/dev/null 2>&1 || true
  git worktree prune >/dev/null 2>&1 || true

  local red_failed green_passed
  red_failed="$(grep -c '^[[:space:]]*--- FAIL: TestParseHeaderRow/' "$red_log" 2>/dev/null || true)"
  green_passed=0
  grep -q '^--- PASS: TestParseHeaderRow ' "$green_log" && green_passed=1

  {
    echo "--- RED (<fix>^ = $RED_TREE)"
    cat "$red_log"
    echo
    echo "--- GREEN (HEAD = $(git rev-parse --short=7 HEAD))"
    cat "$green_log"
  } >> "$artifact"

  local red_fail=0 green_pass=0
  [ "$red_rc" != "0" ] && red_fail=1
  [ "$green_rc" = "0" ] && [ "$green_passed" = "1" ] && green_pass=1

  printf 'RED_TREE=%s\n' "$RED_TREE" >> "$artifact"
  printf 'RED_FAIL=%d\n' "$red_fail" >> "$artifact"
  printf 'RED_FAILED_SUBTESTS=%s\n' "$red_failed" >> "$artifact"
  printf 'GREEN_EXIT=%d\n' "$green_rc" >> "$artifact"
  printf 'GREEN_PASS=%d\n' "$green_pass" >> "$artifact"

  local ok=0
  if [ "$red_fail" = "1" ] && [ "$red_failed" = "3" ] && [ "$green_rc" = "0" ] && [ "$green_pass" = "1" ]; then
    ok=1
  fi
  printf 'R1_OK=%d\n' "$ok" >> "$artifact"

  [ "$ok" = "1" ] || return 1
  token_is "$artifact" RED_TREE "$RED_TREE" || return 1
  token_is "$artifact" RED_FAIL 1 || return 1
  token_is "$artifact" RED_FAILED_SUBTESTS 3 || return 1
  token_is "$artifact" GREEN_EXIT 0 || return 1
  token_is "$artifact" GREEN_PASS 1 || return 1
  token_is "$artifact" R1_OK 1 || return 1
  printf '# RESULT=PASS\n' >> "$artifact"
  return 0
}

# R2：已移除字段守卫子用例 + gofmt。
row_r2() {
  local artifact="$EDIR/R2-legacy-guard.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  local fmtlog="$ROOT/tmp/evidence-$ISSUE/r2-gofmt.log"
  header "$artifact"

  ( cd backend && run_heavy go test ./service -run '^TestParseHeaderRow$/^legacy_fields_ignored$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  ( cd backend && gofmt -l service/instrument_test.go ) > "$fmtlog" 2>&1
  local gofmt_diff=0
  [ -s "$fmtlog" ] && gofmt_diff="$(wc -l < "$fmtlog" | tr -d ' ')"

  {
    echo "--- go test ./service -run '^TestParseHeaderRow\$/^legacy_fields_ignored\$' -v"
    cat "$log"
    echo
    echo "--- gofmt -l service/instrument_test.go"
    cat "$fmtlog"
  } >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GOFMT_DIFF=%s\n' "$gofmt_diff" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  local ok=0
  if [ "$rc" = "0" ] && [ "$gofmt_diff" = "0" ] \
     && token_is "$artifact" LEGACY_IGNORED 1 \
     && token_is "$artifact" LEGACY_COUNT 1 \
     && token_is "$artifact" LEGACY_INDEX 4; then
    ok=1
  fi
  printf 'R2_OK=%d\n' "$ok" >> "$artifact"

  [ "$ok" = "1" ] || return 1
  token_is "$artifact" LEGACY_IGNORED 1 || return 1
  token_is "$artifact" LEGACY_COUNT 1 || return 1
  token_is "$artifact" LEGACY_INDEX 4 || return 1
  token_is "$artifact" GOFMT_DIFF 0 || return 1
  token_is "$artifact" R2_OK 1 || return 1
  printf '# RESULT=PASS\n' >> "$artifact"
  return 0
}

# R3：编译 + 全包编译冒烟（不跑任何用例）。
row_r3() {
  local artifact="$EDIR/R3-build.txt"
  local buildlog="$ROOT/tmp/evidence-$ISSUE/r3-build.log"
  local smokelog="$ROOT/tmp/evidence-$ISSUE/r3-smoke.log"
  header "$artifact"

  ( cd backend && run_heavy go build ./... ) > "$buildlog" 2>&1
  local build_rc=$?
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$smokelog" 2>&1
  local smoke_rc=$?

  {
    echo "--- go build ./..."
    cat "$buildlog"
    echo
    echo "--- go test ./... -run '^\$' (compile smoke)"
    cat "$smokelog"
  } >> "$artifact"

  printf 'BUILD_EXIT=%d\n' "$build_rc" >> "$artifact"
  printf 'COMPILE_SMOKE_EXIT=%d\n' "$smoke_rc" >> "$artifact"

  local ok=0
  if [ "$build_rc" = "0" ] && [ "$smoke_rc" = "0" ]; then ok=1; fi
  printf 'R3_OK=%d\n' "$ok" >> "$artifact"

  [ "$ok" = "1" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  token_is "$artifact" R3_OK 1 || return 1
  printf '# RESULT=PASS\n' >> "$artifact"
  return 0
}

overall=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
  esac
  rc=$?
  if [ "$rc" = "0" ]; then
    echo "$row: PASS"
  else
    echo "$row: FAIL"
    overall=1
  fi
done

exit "$overall"
