#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2764.sh — Evidence Contract 执行器（#2764）。
#
# 用法：bash scripts/verify-2764.sh <r1|r2|r3|r4> [...]
#
#   r1 → docs/evidence/2764/R1-enum-message.txt  POST /instruments/:id/media 的 40003
#        文案（空/空白/非法值 + 原始值不回显 + 无 ASCII / 含 CJK）。
#   r2 → docs/evidence/2764/R2-boundary.txt      合法枚举不被误拒 + 绑定分支 40002
#        文案回归 + 业务码未变（仍 40003）。
#   r3 → docs/evidence/2764/R3-regression.txt    既有媒体/绑定套件回归（本单零翻转）。
#   r4 → docs/evidence/2764/R4-build-docs.txt    编译 / gofmt / 编译冒烟 / api.md §5.10.2。
#
# 每份产物首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# 其后为完整日志与可 grep 的 TOKEN=VALUE 断言行。
#
# 环境（可覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_2764
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="0b500e507ec752f5da587bf91a56b68c50ecfc72"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2764
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-4]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: $0 <r1|r2|r3|r4> [<row> ...]" >&2
      exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3|r4> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_2764}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2764}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
# 链接阶段会写大文件；/tmp 是 tmpfs（容量小），统一落到仓库 tmp（root fs）。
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

# extract_tokens <log> — pull `TOKEN=VALUE` lines emitted by t.Logf.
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

# R1：枚举分支中文文案（空 / 空白 / 非法值 + 原值不回显 + 无 ASCII / 含 CJK）。
row_r1() {
  local artifact="$EDIR/R1-enum-message.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestInstrumentMediaBatchType2764$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" ENUM_INVALID_STATUS 400 || return 1
  token_is "$artifact" ENUM_INVALID_CODE 40003 || return 1
  token_is "$artifact" ENUM_INVALID_MSG 批次类型取值不正确 || return 1
  token_is "$artifact" ENUM_EMPTY_MSG 批次类型不能为空 || return 1
  token_is "$artifact" ENUM_BLANK_MSG 批次类型不能为空 || return 1
  token_is "$artifact" ENUM_RAW_VALUE_ECHOED 0 || return 1
  token_is "$artifact" ENUM_MSG_ASCII 0 || return 1
  token_is "$artifact" ENUM_MSG_CJK 1 || return 1
  grep -q '^--- PASS: TestInstrumentMediaBatchType2764 ' "$log" || return 1
  return 0
}

# R2：合法枚举不被误拒 + 绑定分支文案回归 + 业务码未变。
row_r2() {
  local artifact="$EDIR/R2-boundary.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestInstrumentMediaBatchTypeBoundary2764$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" VALID_ENUM_STATUS 400 || return 1
  token_is "$artifact" VALID_ENUM_CODE 40004 || return 1
  token_is "$artifact" VALID_ENUM_NOT_REJECTED 1 || return 1
  token_is "$artifact" TYPE_ERROR_CODE 40002 || return 1
  token_is "$artifact" TYPE_ERROR_MSG 参数不合法：批次类型类型不正确 || return 1
  token_is "$artifact" ENUM_CODE_UNCHANGED 1 || return 1
  grep -q '^--- PASS: TestInstrumentMediaBatchTypeBoundary2764 ' "$log" || return 1
  return 0
}

# R3：既有媒体 / 绑定套件回归（本单零翻转，断言逐字不变）。
row_r3() {
  local artifact="$EDIR/R3-regression.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers \
      -run '^(TestInstrumentMedia_ExplicitScope_2276|TestBindErrorMessages2604)$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"

  local passed failed
  passed="$(grep -c '^--- PASS: ' "$log" 2>/dev/null || true)"
  failed="$(grep -c '^--- FAIL: ' "$log" 2>/dev/null || true)"
  printf 'REGRESSION_PASSED=%s\n' "$passed" >> "$artifact"
  printf 'REGRESSION_FAILED=%s\n' "$failed" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" REGRESSION_PASSED 2 || return 1
  token_is "$artifact" REGRESSION_FAILED 0 || return 1
  grep -q '^--- PASS: TestInstrumentMedia_ExplicitScope_2276 ' "$log" || return 1
  grep -q '^--- PASS: TestBindErrorMessages2604 ' "$log" || return 1
  return 0
}

# R4：编译 / gofmt / 编译冒烟 / api.md §5.10.2 错误码口径。
row_r4() {
  local artifact="$EDIR/R4-build-docs.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  local fmtlog="$ROOT/tmp/evidence-$ISSUE/r4-gofmt.log"
  local smoke="$ROOT/tmp/evidence-$ISSUE/r4-smoke.log"
  header "$artifact"

  ( cd backend && run_heavy go build ./... ) > "$log" 2>&1
  local build_rc=$?
  ( cd backend && gofmt -l handlers/instrument_media.go handlers/instrument_media_2764_test.go ) > "$fmtlog" 2>&1
  ( cd backend && run_heavy go test ./handlers -run '^$' -count=1 ) > "$smoke" 2>&1
  local smoke_rc=$?

  local gofmt_diff=0
  [ -s "$fmtlog" ] && gofmt_diff="$(wc -l < "$fmtlog" | tr -d ' ')"

  local section doc_code doc_empty doc_invalid
  section="$(awk '/^#### 5\.10\.2 /{flag=1} /^#### 5\.10\.3 /{flag=0} flag' docs/spec/api/api.md)"
  doc_code=0; doc_empty=0; doc_invalid=0
  printf '%s' "$section" | grep -q '40003' && doc_code=1
  printf '%s' "$section" | grep -q '批次类型不能为空' && doc_empty=1
  printf '%s' "$section" | grep -q '批次类型取值不正确' && doc_invalid=1

  {
    echo "--- go build ./..."
    cat "$log"
    echo
    echo "--- gofmt -l (handlers/instrument_media.go handlers/instrument_media_2764_test.go)"
    cat "$fmtlog"
    echo
    echo "--- go test ./handlers -run '^\$' (compile smoke)"
    cat "$smoke"
    echo
    echo "--- api.md §5.10.2 error-code contract"
    printf '%s\n' "$section"
  } >> "$artifact"

  printf 'BUILD_EXIT=%d\n' "$build_rc" >> "$artifact"
  printf 'GOFMT_DIFF=%s\n' "$gofmt_diff" >> "$artifact"
  printf 'COMPILE_SMOKE_EXIT=%d\n' "$smoke_rc" >> "$artifact"
  printf 'API_DOC_ERROR_CODE=%s\n' "$doc_code" >> "$artifact"
  printf 'API_DOC_EMPTY_MSG=%s\n' "$doc_empty" >> "$artifact"
  printf 'API_DOC_INVALID_MSG=%s\n' "$doc_invalid" >> "$artifact"

  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" GOFMT_DIFF 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  token_is "$artifact" API_DOC_ERROR_CODE 1 || return 1
  token_is "$artifact" API_DOC_EMPTY_MSG 1 || return 1
  token_is "$artifact" API_DOC_INVALID_MSG 1 || return 1
  return 0
}

overall=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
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
