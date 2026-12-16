#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2769.sh — Evidence Contract 执行器（#2769）。
#
# 用法：bash scripts/verify-2769.sh <r1|r2|r3|r4|r5> [...]
#
#   r1 → docs/evidence/2769/R1-bind-codes.txt   92 个绑定出口全部 40002（扫描器）
#   r2 → docs/evidence/2769/R2-bind-tables.txt  三张绑定表（32 行码值翻转后全绿）
#   r3 → docs/evidence/2769/R3-endpoints.txt    Issue 表 5 个端点端到端码值
#   r4 → docs/evidence/2769/R4-build.txt        编译 / gofmt / 编译冒烟
#   r5 → docs/evidence/2769/R5-docs.txt         文档口径（无例外 + 码表 + 端点示例）
#
# 每份产物首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="df828e49528cbf557a809d15834090f04e010463"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2769
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,16p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3|r4|r5> [<row> ...]" >&2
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
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_2769}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2769}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild-$ISSUE}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$ISSUE" "$TMPDIR"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-2400}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  printf '# build=%s # commit=%s # dirty=%s\n\n' "$BUILD" "$COMMIT" "$(dirty_flag)" > "$artifact"
}

extract_tokens() {
  local log="$1"
  sed -E 's/^.*\.go:[0-9]+: //' "$log" \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { grep -Fxq "$2=$3" "$1"; }

row_r1() {
  local artifact="$EDIR/R1-bind-codes.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  bash scripts/scan-bind-code.sh --check > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  printf '\n' >> "$artifact"
  bash scripts/scan-bind-code.sh --self-test >> "$log" 2>&1
  local self_rc=$?
  grep -E '^SELF_TEST_' "$log" >> "$artifact" || true

  local ok=0
  if [ "$rc" = "0" ] && [ "$self_rc" = "0" ] \
     && token_is "$artifact" BIND_SITES 92 \
     && token_is "$artifact" CODE_40002 92 \
     && token_is "$artifact" CODE_OTHER 0 \
     && token_is "$artifact" UNRESOLVED 0 \
     && token_is "$artifact" CHECKLIST_COVERED 33 \
     && token_is "$artifact" SCAN_EXIT 0 \
     && token_is "$artifact" SELF_TEST_DETECTED 1 \
     && token_is "$artifact" SELF_TEST_CLEAN 0; then
    ok=1
  fi
  printf 'R1_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

row_r2() {
  local artifact="$EDIR/R2-bind-tables.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  local tables="backend/handlers/bind_error_2603_test.go backend/handlers/bind_error_2604_test.go backend/handlers/bind_error_2605_test.go"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestBindErrorMessages260[345]$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"

  local t03=0 t04=0 t05=0
  grep -q '^--- PASS: TestBindErrorMessages2603 ' "$log" && t03=1
  grep -q '^--- PASS: TestBindErrorMessages2604 ' "$log" && t04=1
  grep -q '^--- PASS: TestBindErrorMessages2605 ' "$log" && t05=1

  local rows_other
  rows_other="$(grep -cE 'code:\s*400(00|01)[,}]' $tables 2>/dev/null | awk -F: '{s+=$NF} END {print s+0}')"
  local rows_only=0
  [ "$rows_other" = "0" ] && rows_only=1

  local want_now want_prev msg_kept=0
  want_now="$(grep -cE 'wantMsg:' $tables | awk -F: '{s+=$NF} END {print s+0}')"
  want_prev="$(git show "${COMMIT}^:backend/handlers/bind_error_2603_test.go" 2>/dev/null | grep -cE 'wantMsg:' || true)"
  for f in bind_error_2604_test.go bind_error_2605_test.go; do
    want_prev=$((want_prev + $(git show "${COMMIT}^:backend/handlers/$f" 2>/dev/null | grep -cE 'wantMsg:' || true)))
  done
  [ "$want_now" = "$want_prev" ] && msg_kept=1

  {
    echo
    echo "--- table code scan (must be 0 rows still on 40000/40001)"
    echo "ROWS_STILL_OLD=${rows_other}"
    echo "WANTMSG_NOW=${want_now} WANTMSG_PREV=${want_prev}"
  } >> "$artifact"

  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"
  printf 'TABLE_2603_PASS=%d\n' "$t03" >> "$artifact"
  printf 'TABLE_2604_PASS=%d\n' "$t04" >> "$artifact"
  printf 'TABLE_2605_PASS=%d\n' "$t05" >> "$artifact"
  printf 'ROWS_40002_ONLY=%d\n' "$rows_only" >> "$artifact"
  printf 'MSG_ASSERTS_KEPT=%d\n' "$msg_kept" >> "$artifact"

  local ok=0
  if [ "$rc" = "0" ] && [ "$t03$t04$t05" = "111" ] && [ "$rows_only" = "1" ] && [ "$msg_kept" = "1" ]; then
    ok=1
  fi
  printf 'R2_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

row_r3() {
  local artifact="$EDIR/R3-endpoints.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestBindCode2769Endpoints$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  local ok=0
  if [ "$rc" = "0" ] \
     && token_is "$artifact" LEASE_CODE 40002 \
     && token_is "$artifact" DEPOSIT_CODE 40002 \
     && token_is "$artifact" CATEGORY_CODE 40002 \
     && token_is "$artifact" MERCHANT_CODE 40002 \
     && token_is "$artifact" GIFT_VALIDATION_CODE 40002 \
     && token_is "$artifact" HTTP_ALL_400 1 \
     && token_is "$artifact" MSG_UNCHANGED 1; then
    ok=1
  fi
  printf 'R3_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

row_r4() {
  local artifact="$EDIR/R4-build.txt"
  local buildlog="$ROOT/tmp/evidence-$ISSUE/r4-build.log"
  local fmtlog="$ROOT/tmp/evidence-$ISSUE/r4-gofmt.log"
  local smokelog="$ROOT/tmp/evidence-$ISSUE/r4-smoke.log"
  header "$artifact"

  ( cd backend && run_heavy go build ./... ) > "$buildlog" 2>&1
  local build_rc=$?
  ( cd backend && gofmt -l $(git diff --name-only "${COMMIT}^"..HEAD -- 'backend/handlers/*.go' | sed 's|^backend/||') ) > "$fmtlog" 2>&1
  local gofmt_diff=0
  [ -s "$fmtlog" ] && gofmt_diff="$(wc -l < "$fmtlog" | tr -d ' ')"
  ( cd backend && run_heavy go test ./handlers -run '^$' -count=1 ) > "$smokelog" 2>&1
  local smoke_rc=$?

  {
    echo "--- go build ./..."
    cat "$buildlog"
    echo
    echo "--- gofmt -l (changed handlers)"
    cat "$fmtlog"
    echo
    echo "--- go test ./handlers -run '^\$' (compile smoke)"
    cat "$smokelog"
  } >> "$artifact"

  printf 'BUILD_EXIT=%d\n' "$build_rc" >> "$artifact"
  printf 'GOFMT_DIFF=%s\n' "$gofmt_diff" >> "$artifact"
  printf 'COMPILE_SMOKE_EXIT=%d\n' "$smoke_rc" >> "$artifact"

  local ok=0
  if [ "$build_rc" = "0" ] && [ "$gofmt_diff" = "0" ] && [ "$smoke_rc" = "0" ]; then ok=1; fi
  printf 'R4_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

row_r5() {
  local artifact="$EDIR/R5-docs.txt"
  local doc="docs/spec/api/api.md"
  header "$artifact"

  local sec13 sec144
  sec13="$(awk '/^### 1\.3 /{f=1} /^### 1\.4 /{f=0} f' "$doc")"
  sec144="$(awk '/^### 14\.4 /{f=1} /^### 14\.5 /{f=0} f' "$doc")"

  local no_exc=0 def=0 legacy=0 endpoint=0

  # §1.3：口径限定到 bindmsg 出口（「统一出口」+「一律」+「无例外」），并显式登记
  # 尚未迁移的手写分支与其跟踪 Issue（#2769 Round 1 Bug 2）。
  printf '%s' "$sec13" | grep -q '统一出口' \
    && printf '%s' "$sec13" | grep -q '一律' \
    && printf '%s' "$sec13" | grep -q '无例外' \
    && printf '%s' "$sec13" | grep -q '尚未迁移' \
    && printf '%s' "$sec13" | grep -q '#2863' \
    && ! printf '%s' "$sec13" | grep -q 'instrument` 状态更新分支为 `40001' \
    && no_exc=1

  # §14.4：40002 行必须限定为 bindmsg 出口的绑定失败；40000 必须标历史码。
  printf '%s' "$sec144" | grep -q 'bindmsg' \
    && printf '%s' "$sec144" | grep -q '40002.*绑定失败' \
    && def=1
  printf '%s' "$sec144" | grep -q '40000.*历史码' && legacy=1

  # 端点示例逐行语义（#2769 Round 1 Bug 1：值被改≠值对）：
  #   ① 手写绑定分支（CategoryID 绑定失败）仍是 40001，且标注待 #2863 收敛；
  #   ② 业务校验（level_id 必填，ShouldBindJSON 成功之后）必须是 40001；
  #   ③ 负例：不得再出现 40002 + level_id 的组合。
  local bind_row biz_row
  bind_row="$(grep -F "Field validation for 'CategoryID' failed" "$doc" | head -1)"
  biz_row="$(grep -F '"level_id is required"' "$doc" | head -1)"
  local handwritten=0 business=0 wrong=0
  printf '%s' "$bind_row" | grep -q '"code": 40001' \
    && printf '%s' "$bind_row" | grep -q '#2863' \
    && handwritten=1
  printf '%s' "$biz_row" | grep -q '"code": 40001' && business=1
  grep -qF '"code": 40002, "message": "level_id is required"' "$doc" && wrong=1
  if [ "$handwritten" = "1" ] && [ "$business" = "1" ] && [ "$wrong" = "0" ]; then endpoint=1; fi

  # 跟踪 Issue 必须在三处（§1.3 / §14.4 / 端点示例）可追溯，不得只写「归 #2778」。
  local ref_count
  ref_count="$(grep -c '#2863' "$doc")"
  local ref_ok=0
  [ "${ref_count:-0}" -ge 3 ] && ref_ok=1

  {
    echo "--- §1.3 (binding failure rule)"
    printf '%s\n' "$sec13"
    echo
    echo "--- §14.4 (code table head)"
    printf '%s\n' "$sec144" | head -12
    echo
    echo "--- endpoint rows (semantic)"
    printf '%s\n' "$bind_row"
    printf '%s\n' "$biz_row"
    echo
    echo "--- negative: 40002 + level_id rows (must be 0)"
    grep -cF '"code": 40002, "message": "level_id is required"' "$doc" || true
  } >> "$artifact"

  printf 'API_BIND_RULE_NO_EXCEPTION=%d\n' "$no_exc" >> "$artifact"
  printf 'API_40002_DEF=%d\n' "$def" >> "$artifact"
  printf 'API_40000_LEGACY=%d\n' "$legacy" >> "$artifact"
  printf 'API_ENDPOINT_BIND_CODES=%d\n' "$endpoint" >> "$artifact"
  printf 'API_ENDPOINT_HANDWRITTEN_40001=%d\n' "$handwritten" >> "$artifact"
  printf 'API_ENDPOINT_BUSINESS_40001=%d\n' "$business" >> "$artifact"
  printf 'API_PENDING_ISSUE_REF=%d\n' "$ref_ok" >> "$artifact"
  printf 'API_WRONG_40002_ROWS=%d\n' "$wrong" >> "$artifact"

  local ok=0
  if [ "$no_exc$def$legacy$endpoint" = "1111" ] && [ "$ref_ok" = "1" ]; then ok=1; fi
  printf 'R5_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

overall=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
  esac
  rc=$?
  if [ "$rc" = "0" ]; then echo "$row: PASS"; else echo "$row: FAIL"; overall=1; fi
done
exit "$overall"
