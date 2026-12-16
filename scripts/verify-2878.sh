#!/usr/bin/env bash
# verify-2878.sh — Evidence Contract 执行器（#2878 S2 维修族绑定分支迁移样板）。
#
# 用法：bash scripts/verify-2878.sh <r1|r2|r3|r4|r5|r6>
#
#   r1 → docs/evidence/2878/R1-bind-failures.txt       （20 处绑定失败 → 400/40002/bindmsg）
#   r2 → docs/evidence/2878/R2-business-branches.txt   （6 处业务支逐字中文 + F1 保持）
#   r3 → docs/evidence/2878/R3-instrument-regression.txt（既有 instrument 用例回归）
#   r4 → docs/evidence/2878/R4-gate-report.txt         （S1 闸门：22 站点全 OK）
#   r5 → docs/evidence/2878/R5-red-green.txt           （修前必红 / 修后必绿 + S1 self-test）
#   r6 → docs/evidence/2878/R6-build-ascii.txt         （编译冒烟 + ASCII 闸）
#
# 产物首行：`# build=1.0.<fix 短码> # commit=<fix 完整 sha> # dirty=<true|false>`
# 其余行为 KEY=VALUE 断言行，末行 `RESULT: PASS|FAIL`；dirty=true 判失败。
# 重命令（go test / go build）经 scripts/heavy-run.sh（host 锁，#2651）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="e1f2b93b984cccb68e4ead9a066e779c23e3ab71"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2878
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    echo "Usage: bash scripts/verify-2878.sh r1|r2|r3|r4|r5|r6" >&2
    exit 2
    ;;
esac

if ! command -v go >/dev/null 2>&1; then
  echo "INFRA_MISSING:go" >&2
  exit 2
fi

FIX_REF="${FIX_REF:-}"
if [ -z "$FIX_REF" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
[ -n "$FIX_REF" ] || FIX_REF="$(git rev-parse HEAD)"
COMMIT="$(git rev-parse "$FIX_REF")"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
BASE_REF="${BASE_REF:-origin/develop}"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

mkdir -p "$EDIR" "$SCRATCH"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  if [ -z "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    echo false
  else
    echo true
  fi
}

header() {
  mkdir -p "$(dirname "$1")"
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)" > "$1"
}

token_is() { grep -Fxq "$2=$3" "$1"; }

assert_token() { # <artifact> <token> <expected> <fails>
  local artifact="$1" tok="$2" want="$3" fails="${4:-0}"
  if token_is "$artifact" "$tok" "$want"; then echo "$fails"; else echo $((fails + 1)); fi
}

collect_tokens() { # <artifact> <log> <prefix-regex>
  grep -oE "$3" "$2" 2>/dev/null | sort -u >> "$1" || true
}

finish() {
  local artifact="$1" row="$2" fails="$3"
  if [ "$fails" = "0" ] && [ "$(dirty_flag)" = "false" ]; then
    printf '%s_OK=1\n' "$row" >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    echo "ARTIFACT:$artifact"
    sed -n '2,$p' "$artifact" | sed 's/^/  /'
    echo "RESULT: PASS"
    return 0
  fi
  printf '# RESULT=FAIL (FAIL=%s dirty=%s)\n' "$fails" "$(dirty_flag)" >> "$artifact"
  echo "ARTIFACT:$artifact"
  sed -n '2,$p' "$artifact" | sed 's/^/  /'
  echo "RESULT: FAIL"
  return 1
}

go_test_row() { # <artifact> <log> <run-regex>
  local artifact="$1" log="$2" pattern="$3" rc
  ( cd backend && run_heavy go test ./handlers -run "$pattern" -count=1 -v ) > "$log" 2>&1
  rc=$?
  collect_tokens "$artifact" "$log" '^(BIND|BIZ|F1)_[A-Z0-9_]+=[0-9]+'
  echo "$rc"
}

row_r1() {
  local artifact="$EDIR/R1-bind-failures.txt" log="$SCRATCH/r1.log" fails=0 rc
  header "$artifact"
  rc="$(go_test_row "$artifact" "$log" '^TestBindMigration2878_BindFailure$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for pair in BIND_CASES=20 BIND_400=20 BIND_40002=20 BIND_MSG_FROM_BINDMSG=20 \
              BIND_ERRTEXT_LEAK=0 BIND_CJK=20 BIND_SUBTESTS_FAIL=0; do
    fails="$(assert_token "$artifact" "${pair%%=*}" "${pair#*=}" "$fails")"
  done
  finish "$artifact" R1 "$fails"
}

row_r2() {
  local artifact="$EDIR/R2-business-branches.txt" log="$SCRATCH/r2.log" fails=0 rc
  header "$artifact"
  rc="$(go_test_row "$artifact" "$log" '^TestBindMigration2878_BusinessBranch$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for pair in BIZ_CASES=6 BIZ_40002=6 BIZ_BINDMSG_PREFIX=0 BIZ_CJK=6 BIZ_MSG_EXACT=6 \
              F1_LEVEL_ID_ASSERT_KEPT=1; do
    fails="$(assert_token "$artifact" "${pair%%=*}" "${pair#*=}" "$fails")"
  done
  finish "$artifact" R2 "$fails"
}

row_r3() {
  local artifact="$EDIR/R3-instrument-regression.txt" log="$SCRATCH/r3.log" fails=0 rc
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestCreateInstrument' -count=1 -v ) > "$log" 2>&1
  rc=$?
  printf 'REGRESSION_EXIT=%d\n' "$rc" >> "$artifact"
  local failsCount
  failsCount="$(grep -c -E '^--- FAIL' "$log" 2>/dev/null || true)"
  printf 'REGRESSION_FAILS=%s\n' "${failsCount:-0}" >> "$artifact"
  # F1：既有 level_id 业务断言必须仍在（40001 + level_id is required），不得被翻成 40002。
  local f1=0
  if grep -q '40001' backend/handlers/instrument_create_test.go 2>/dev/null &&
     grep -q 'level_id is required' backend/handlers/instrument_create_test.go 2>/dev/null; then
    f1=1
  fi
  printf 'F1_LEVEL_ID_ASSERT_KEPT=%d\n' "$f1" >> "$artifact"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  [ "${failsCount:-0}" = "0" ] || fails=$((fails + 1))
  [ "$f1" = "1" ] || fails=$((fails + 1))
  finish "$artifact" R3 "$fails"
}

row_r4() {
  local artifact="$EDIR/R4-gate-report.txt" log="$SCRATCH/r4.log" fails=0
  header "$artifact"
  bash scripts/scan-bind-code.sh --report > "$log" 2>&1
  # 前置条件：S1 指标必须存在（缺失/为 0 → PRECONDITION_FAIL）。
  local handwritten precondition=0
  handwritten="$(sed -n 's/^HANDWRITTEN_BIND_SITES=//p' "$log" | head -1)"
  [ -n "$handwritten" ] && [ "${handwritten:-0}" -gt 0 ] || precondition=1
  printf 'PRECONDITION_FAIL=%d\n' "$precondition" >> "$artifact"
  [ "$precondition" = "0" ] || fails=$((fails + 1))

  local scope_ok scope_violation scope_allow unresolved anchor_miss delta
  scope_ok="$(grep -E '^OK: (instrument|instrument_batch_import|repair|repair_admin|repair_config|repair_request)\.go:' "$log" | wc -l | tr -d ' ')"
  scope_violation="$(grep -E '^VIOLATION: (instrument|instrument_batch_import|repair|repair_admin|repair_config|repair_request)\.go:' "$log" | wc -l | tr -d ' ')"
  scope_allow="$(sed -n 's/^HANDWRITTEN_ALLOWLISTED=//p' "$log" | head -1)"
  unresolved="$(sed -n 's/^UNRESOLVED=//p' "$log" | head -1)"
  anchor_miss="$(sed -n 's/^ANCHOR_MISS=//p' "$log" | head -1)"
  # 本单改动站点数 = 6 文件全 OK 站点（22）− 计划 §0 的 2 个基线站点
  # （instrument.go 的 UpdateInstrumentStatus / BatchDeleteInstruments，只作 R4 OK 计数）。
  # 注：instrument_batch_import 在 S1 基线里属 exit-class（不在手写基线），但仍是本单
  # 迁移的 20 处之一，因此按「站点数差分」而非 BASELINE_DIFF 行数计算（后者为 19）。
  local baseline_ok
  baseline_ok="$(grep -cE '^OK: instrument\.go:(UpdateInstrumentStatus|BatchDeleteInstruments)' "$log" 2>/dev/null || true)"
  delta=$(( ${scope_ok:-0} - ${baseline_ok:-0} ))

  printf 'SCOPE_OK=%s\n' "${scope_ok:-0}" >> "$artifact"
  printf 'SCOPE_VIOLATION=%s\n' "${scope_violation:-0}" >> "$artifact"
  printf 'SCOPE_ALLOWLISTED=%s\n' "${scope_allow:-x}" >> "$artifact"
  printf 'UNRESOLVED=%s\n' "${unresolved:-x}" >> "$artifact"
  printf 'ANCHOR_MISS=%s\n' "${anchor_miss:-x}" >> "$artifact"
  printf 'DELTA_HANDWRITTEN_OK=%s\n' "${delta:-0}" >> "$artifact"

  for pair in SCOPE_OK=22 SCOPE_VIOLATION=0 SCOPE_ALLOWLISTED=0 UNRESOLVED=0 ANCHOR_MISS=0 \
              DELTA_HANDWRITTEN_OK=20 PRECONDITION_FAIL=0; do
    fails="$(assert_token "$artifact" "${pair%%=*}" "${pair#*=}" "$fails")"
  done
  finish "$artifact" R4 "$fails"
}

row_r5() {
  local artifact="$EDIR/R5-red-green.txt" fails=0
  local greenlog="$SCRATCH/r5-green.log" redlog="$SCRATCH/r5-red.log"
  header "$artifact"

  # 绿：修后树两个用例必须通过。
  local green_rc
  ( cd backend && run_heavy go test ./handlers -run '^TestBindMigration2878_(BindFailure|BusinessBranch)$' -count=1 ) > "$greenlog" 2>&1
  green_rc=$?
  printf 'GREEN_EXIT=%d\n' "$green_rc" >> "$artifact"
  [ "$green_rc" = "0" ] || fails=$((fails + 1))

  # 红：BASE_REF 树（修前实现）+ 本单新增测试文件 → 必须判红且判据明确（40002 计数不足）。
  local red_dir="$SCRATCH/red-tree"
  rm -rf "$red_dir"
  mkdir -p "$red_dir"
  if git archive "$BASE_REF" | tar -x -C "$red_dir" 2>/dev/null; then
    cp backend/handlers/bind_migration_2878_test.go "$red_dir/backend/handlers/bind_migration_2878_test.go"
    local red_rc
    ( cd "$red_dir/backend" && run_heavy go test ./handlers -run '^TestBindMigration2878_BindFailure$' -count=1 -v ) > "$redlog" 2>&1
    red_rc=$?
  else
    red_rc=99
    : > "$redlog"
  fi
  printf 'RED_EXIT=%d\n' "$red_rc" >> "$artifact"
  local red_decisive=0
  local red_40002
  red_40002="$(sed -n 's/^BIND_40002=//p' "$redlog" | head -1)"
  if [ "$red_rc" != "0" ] && [ -n "$red_40002" ] && [ "${red_40002:-0}" -lt 20 ]; then
    red_decisive=1
  fi
  printf 'RED_DECISIVE=%d\n' "$red_decisive" >> "$artifact"
  [ "$red_decisive" = "1" ] || fails=$((fails + 1))

  # S1 self-test：闸门夹具必须仍能判「手写分支」为红。
  local stlog="$SCRATCH/r5-selftest.log" st_rc
  bash scripts/scan-bind-code.sh --self-test > "$stlog" 2>&1
  st_rc=$?
  local st_red
  st_red="$(sed -n 's/^SELF_TEST_HANDWRITTEN_RED=//p' "$stlog" | head -1)"
  printf 'SELFTEST_EXIT=%d\n' "$st_rc" >> "$artifact"
  printf 'SELF_TEST_HANDWRITTEN_RED=%s\n' "${st_red:-x}" >> "$artifact"
  [ "$st_rc" = "0" ] || fails=$((fails + 1))
  [ "${st_red:-0}" = "1" ] || fails=$((fails + 1))

  finish "$artifact" R5 "$fails"
}

row_r6() {
  local artifact="$EDIR/R6-build-ascii.txt" fails=0
  local buildlog="$SCRATCH/r6-build.log" asciilog="$SCRATCH/r6-ascii.log"
  header "$artifact"

  local build_rc
  ( cd backend && run_heavy go build ./... ) > "$buildlog" 2>&1
  build_rc=$?
  printf 'BUILD_EXIT=%d\n' "$build_rc" >> "$artifact"
  [ "$build_rc" = "0" ] || fails=$((fails + 1))

  bash scripts/scan-ascii-messages.sh --report > "$asciilog" 2>&1
  local ascii_new ascii_total scan_exit
  ascii_new="$(sed -n 's/^NEW_ASCII=//p' "$asciilog" | head -1)"
  ascii_total="$(sed -n 's/^NEW_EXPR=//p' "$asciilog" | head -1)"
  printf 'ASCII_NEW=%s\n' "${ascii_new:-x}" >> "$artifact"
  printf 'ASCII_NEW_EXPR=%s\n' "${ascii_total:-x}" >> "$artifact"

  bash scripts/scan-ascii-messages.sh --check > /dev/null 2>&1
  scan_exit=$?
  printf 'ASCII_SCAN_EXIT=%d\n' "$scan_exit" >> "$artifact"

  [ "${ascii_new:-1}" = "0" ] || fails=$((fails + 1))
  [ "${ascii_total:-1}" = "0" ] || fails=$((fails + 1))
  [ "$scan_exit" = "0" ] || fails=$((fails + 1))
  finish "$artifact" R6 "$fails"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
esac
