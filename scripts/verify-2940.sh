#!/usr/bin/env bash
# verify-2940.sh — Evidence Contract executor for #2940.
#
# Usage: bash scripts/verify-2940.sh <r1|r2|r3|r4> [<row> ...]
#
#   r1 → docs/evidence/2940/R1-redgreen.txt     父提交树 4 条必红 / 修后 HEAD 4 条必绿 + 语义 token
#   r2 → docs/evidence/2940/R2-related.txt      同族回归集（#2766 守卫 / 激活路径 / 2364 / 2366 / 2309）
#   r3 → docs/evidence/2940/R3-build.txt        go build ./... + 编译冒烟（-run '^$'）
#   r4 → docs/evidence/2940/R4-scope.txt        diff 作用域：只改 _test.go，生产代码零改动
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
#
# Environment overrides (defaults match this host):
#   POSTGRES_HOST / POSTGRES_PORT / POSTGRES_USER / POSTGRES_PASSWORD
#   TUNELOOP_DB / TUNELOOP_TEST_DB / TMPDIR / BASE_REF
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="8e229584f4d809fad7fb173063f86dc27408c5f3"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2940
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-4]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1..r4> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1..r4> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
BASE_REF="${BASE_REF:-$(git merge-base HEAD origin/develop 2>/dev/null || git rev-parse HEAD^)}"

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_${ISSUE}}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_${ISSUE}}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$TMPDIR}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$ISSUE" "$TMPDIR" || exit 2

# 本单的 4 条修复用例（红/绿两侧同一集合）。
TEST_TARGETS='^(TestCreateUser2309_LocalTxFailurePurgesIAM|TestCreateUser2309_BindFailurePurgesIAM|TestCreateUserMissingUsername_2366|TestResolveMerchantScopePreFixRed_2364)$'
# 同族回归集：守卫单测 + 激活回滚三条 + 2366 其余 + 2364 R1/R2 + 本单 4 条。
TEST_RELATED='^(TestCreateUser2766_ScopeGuardRedGreen|TestCreateUser2766_ScopeMatrix|TestActivateUser2309_BindFailurePurgesIAM|TestActivateUser2309_PermissionFailurePurgesIAM|TestActivateUser2309_LocalUpdateFailurePurgesIAM|TestCreateUserBlankUsername_2366|TestCreateUserUsernameOnly_2366|TestCreateUserEmptyContactNoConflict_2366|TestCreateMerchantDirectMerchantScope_2364|TestResolveMerchantScopePreFixRed_2364|TestCreateUser2309_LocalTxFailurePurgesIAM|TestCreateUser2309_BindFailurePurgesIAM|TestCreateUserMissingUsername_2366)$'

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

provenance() { printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"; }

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\nGENERATED_AT_HEAD=%s\nFIX_REF=%s\n' "$(git rev-parse HEAD)" "$COMMIT" >> "$artifact"
}

# extract_tokens <log> — pull `TOKEN=VALUE` lines emitted via t.Logf.
extract_tokens() {
  grep -E '[A-Z][A-Za-z0-9_]+=' "$1" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Eq "^$2=$3$" "$1"
}

# case_status <go-test-log> <test-name> → PASS | FAIL | MISSING
case_status() {
  if grep -qE "^--- FAIL: $2 " "$1"; then echo "FAIL"
  elif grep -qE "^--- PASS: $2 " "$1"; then echo "PASS"
  else echo "MISSING"; fi
}

# R1: 父提交树 4 条必红 / 修后 HEAD 4 条必绿 + 语义 token。
row_r1() {
  local artifact="$EDIR/R1-redgreen.txt"
  local red_log="$ROOT/tmp/evidence-$ISSUE/r1.red.log"
  local green_log="$ROOT/tmp/evidence-$ISSUE/r1.green.log"
  local base_wt="$ROOT/tmp/verify-2940-base"
  local base_full red_rc green_rc
  base_full="$(git rev-parse "$BASE_REF")"

  header "$artifact"
  printf 'BASE_REF=%s\n' "$base_full" >> "$artifact"
  [ "${#base_full}" = "40" ] || return 1

  # 父提交树（= claim base / origin/develop 分叉点）：临时 worktree 跑同一集合，结束后清掉。
  git worktree remove --force "$base_wt" >/dev/null 2>&1 || true
  rm -rf "$base_wt"
  git worktree add --detach "$base_wt" "$base_full" >/dev/null 2>&1 || return 1
  ( cd "$base_wt/backend" && run_heavy go test ./handlers -run "$TEST_TARGETS" -count=1 -v ) > "$red_log" 2>&1
  red_rc=$?
  git worktree remove --force "$base_wt" >/dev/null 2>&1 || true

  ( cd backend && run_heavy go test ./handlers -run "$TEST_TARGETS" -count=1 -v ) > "$green_log" 2>&1
  green_rc=$?

  local r_local r_bind r_2366 r_2364 g_local g_bind g_2366 g_2364
  r_local="$(case_status "$red_log" TestCreateUser2309_LocalTxFailurePurgesIAM)"
  r_bind="$(case_status "$red_log" TestCreateUser2309_BindFailurePurgesIAM)"
  r_2366="$(case_status "$red_log" TestCreateUserMissingUsername_2366)"
  r_2364="$(case_status "$red_log" TestResolveMerchantScopePreFixRed_2364)"
  g_local="$(case_status "$green_log" TestCreateUser2309_LocalTxFailurePurgesIAM)"
  g_bind="$(case_status "$green_log" TestCreateUser2309_BindFailurePurgesIAM)"
  g_2366="$(case_status "$green_log" TestCreateUserMissingUsername_2366)"
  g_2364="$(case_status "$green_log" TestResolveMerchantScopePreFixRed_2364)"

  {
    echo "--- pre-fix tree ($base_full) exit=$red_rc"
    grep -E '^(--- (PASS|FAIL): |ok |FAIL)' "$red_log" || true
    echo "--- fixed tree (HEAD) exit=$green_rc"
    grep -E '^(--- (PASS|FAIL): |ok |FAIL)' "$green_log" || true
  } >> "$artifact"
  extract_tokens "$green_log" >> "$artifact"
  printf 'RED_EXIT=%d\nRED_2309_LOCAL=%s\nRED_2309_BIND=%s\nRED_2366_MISSING=%s\nRED_2364_CASE3=%s\n' \
    "$red_rc" "$r_local" "$r_bind" "$r_2366" "$r_2364" >> "$artifact"
  printf 'GREEN_EXIT=%d\nGREEN_2309_LOCAL=%s\nGREEN_2309_BIND=%s\nGREEN_2366_MISSING=%s\nGREEN_2364_CASE3=%s\n' \
    "$green_rc" "$g_local" "$g_bind" "$g_2366" "$g_2364" >> "$artifact"

  [ "$green_rc" = "0" ] || return 1
  token_is "$artifact" RED_2309_LOCAL FAIL || return 1
  token_is "$artifact" RED_2309_BIND FAIL || return 1
  token_is "$artifact" RED_2366_MISSING FAIL || return 1
  token_is "$artifact" RED_2364_CASE3 FAIL || return 1
  token_is "$artifact" GREEN_2309_LOCAL PASS || return 1
  token_is "$artifact" GREEN_2309_BIND PASS || return 1
  token_is "$artifact" GREEN_2366_MISSING PASS || return 1
  token_is "$artifact" GREEN_2364_CASE3 PASS || return 1
  token_is "$artifact" MISSING_USERNAME_CODE 40002 || return 1
  token_is "$artifact" LOCAL_INSERT_ATTEMPT 1 || return 1
  token_is "$artifact" PURGE_CALLS_LOCAL 1 || return 1
  token_is "$artifact" PURGE_CALLS_BIND 1 || return 1
  token_is "$artifact" MERCHANT_SCOPE_CASE3_HTTP 500 || return 1
  return 0
}

# R2: 同族回归集全绿。
row_r2() {
  local artifact="$EDIR/R2-related.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"

  ( cd backend && run_heavy go test ./handlers -run "$TEST_RELATED" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  local fail_n pass_n ok_n
  fail_n="$(grep -cE '^--- FAIL: ' "$log" 2>/dev/null || true)"
  pass_n="$(grep -cE '^--- PASS: ' "$log" 2>/dev/null || true)"
  fail_n="${fail_n:-0}"; pass_n="${pass_n:-0}"
  ok_n=0
  grep -qE '^ok  ' "$log" && ok_n=1

  {
    echo "--- related regression set exit=$rc"
    grep -E '^(--- (PASS|FAIL): |ok |FAIL)' "$log" || true
  } >> "$artifact"
  printf 'RELATED_EXIT=%d\nRELATED_FAIL=%s\nRELATED_TESTS=%s\nRELATED_OK=%s\n' \
    "$rc" "$fail_n" "$pass_n" "$ok_n" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" RELATED_FAIL 0 || return 1
  token_is "$artifact" RELATED_OK 1 || return 1
  [ "$pass_n" -ge 8 ] || return 1
  return 0
}

# R3: 编译 + 编译冒烟。
row_r3() {
  local artifact="$EDIR/R3-build.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  header "$artifact"

  local build_rc=1 smoke_rc=1
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1 && build_rc=0
  ( cd backend && run_heavy go test ./handlers -run '^$' -count=1 ) > "$log.smoke" 2>&1 && smoke_rc=0

  {
    echo "--- go build ./... exit=$build_rc"
    tail -5 "$log.build" || true
    echo "--- compile smoke: go test ./handlers -run '^\$' exit=$smoke_rc"
    tail -5 "$log.smoke" || true
  } >> "$artifact"
  printf 'BUILD_EXIT=%d\nCOMPILE_SMOKE_EXIT=%d\n' "$build_rc" "$smoke_rc" >> "$artifact"

  [ "$build_rc" = "0" ] && [ "$smoke_rc" = "0" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  return 0
}

# R4: 作用域 —— 只改 3 个 _test.go，生产代码零改动。
row_r4() {
  local artifact="$EDIR/R4-scope.txt"
  local base_full changed backend_changed non_test
  base_full="$(git rev-parse "$BASE_REF")"
  header "$artifact"
  printf 'BASE_REF=%s\n' "$base_full" >> "$artifact"

  changed="$(git diff --name-only "$base_full"..HEAD -- backend || true)"
  backend_changed="$(printf '%s\n' "$changed" | sed '/^$/d' | wc -l | tr -d ' ')"
  non_test="$(printf '%s\n' "$changed" | sed '/^$/d' | grep -v '_test\.go$' | wc -l | tr -d ' ')"

  {
    echo "--- changed backend files vs $base_full"
    printf '%s\n' "$changed" | sed '/^$/d'
  } >> "$artifact"
  printf 'BACKEND_CHANGED=%s\nNON_TEST_CHANGED=%s\n' "$backend_changed" "$non_test" >> "$artifact"

  [ "$backend_changed" = "3" ] || return 1
  [ "$non_test" = "0" ] || return 1
  printf '%s\n' "$changed" | grep -q 'user_staff_rollback_2309_test.go' || return 1
  printf '%s\n' "$changed" | grep -q 'user_staff_username_only_2366_test.go' || return 1
  printf '%s\n' "$changed" | grep -q 'user_staff_merchant_scope_2364_test.go' || return 1
  return 0
}

RC=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
  esac
  rc=$?
  if [ "$rc" = "0" ]; then
    echo "ROW:$row:PASS"
  else
    echo "ROW:$row:FAIL(rc=$rc)"
    RC=1
  fi
done
exit "$RC"
